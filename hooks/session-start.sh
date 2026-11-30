#!/usr/bin/env bash
[[ "${MAESTRO_OFF:-0}" == 1 ]] && exit 0
# maestro hooks/session-start.sh — E2 / S-201
#
# Injeta o bloco <maestro-routing> no contexto da sessão (stdout), compila a
# política do gate para $MAESTRO_GATE_POLICY (default $MAESTRO_HOME/gate-policy.sh;
# E26: por sessão, para N gerentes na mesma máquina) — fonte de verdade única:
# config/routing-table.yaml), limpa decision records expirados e rotaciona o log.
#
# REGRAS DURAS (CLAUDE.md + CONTRATO):
#  - bash puro: NUNCA invoca Bun, nunca importa src/. `jq` é opcional aqui.
#  - kill-switch é a primeira coisa executada depois do source.
#  - QUALQUER falha degrada com exit 0 + aviso no stderr. Uma sessão que não
#    abre por causa do Maestro é o pior desfecho possível — nada aqui bloqueia.
#  - orçamento de saída: 8000 bytes (API_SPEC §1, proxy de ~2k tokens).
#    Ordem de truncamento: heurísticas → índice do roster → (rede de segurança)
#    rotas/workflows → profile → bindings → gates humanos. session_id e
#    instrução canônica NUNCA truncam.
#
# S-401 — o bloco `bindings:` do YAML (step → skill:/agent:/native:) é injetado
# como seção própria: é ele que transforma `investigate` de palavra solta em
# comando verificável. Fica ACIMA das rotas na prioridade de orçamento porque é
# instrução de execução; rotas e roster são material de referência.
#
# S-501 — gates humanos. O gate NÃO é hook novo: `workflows.*.gate` vira uma
# instrução curta na injeção ("pare, pergunte, espere resposta"). `gate: plan`
# casa com o plan mode nativo (aprovação de um toque, que é o que torna o gate
# aprovável do telefone); `gate: ship` é confirmação explícita em texto. A lista
# de workflows de cada gate é DERIVADA do YAML — o texto da pergunta é curado
# aqui porque quem responde está no telefone e precisa de 1 palavra.
#
# Overrides de ambiente (usados pelos testes; os defaults valem em produção):
#   MAESTRO_ROUTING_TABLE      caminho do routing-table.yaml
#   MAESTRO_AGENTS_DIR         diretório do roster
#   MAESTRO_INJECTION_BUDGET   teto em bytes da injeção
#   CLAUDE_PROJECT_DIR         raiz do projeto (onde mora o .maestro.yaml)
#
# S-303 — filtro do roster por `experts:` do .maestro.yaml (DATA_MODEL §2).
# Semântica decidida aqui (a spec só fixa o caso feliz; o resto é degradação):
#   `experts` ausente/nulo ....... sem opinião do projeto → roster INTEIRO
#   `experts: [golang-pro]` ...... só os nomes listados que existam no roster
#   `experts: []` ................ intenção explícita de "nenhum" → roster VAZIO
#                                  (a seção continua existindo, dizendo o porquê)
#   nome que não existe no roster  avisa no stderr, ignora o nome e segue com o
#                                  resto da lista — nunca quebra a sessão
#   TODOS os nomes inexistentes .. é erro de config, não intenção: avisa e volta
#                                  ao roster inteiro (perder o roster por causa
#                                  de um typo é pior do que exibi-lo demais)
# O filtro roda ANTES do orçamento de 8000 bytes: declarar `experts` é também a
# forma de caber mais coisa útil na injeção, nunca de estourá-la.
#
# E25/S-2502 — preâmbulo graduado (`preamble:` no .maestro.yaml). O Maestro
# injetava o MESMO catálogo em toda sessão de todo projeto; projeto cuja rota é
# óbvia e cujo diretor é sempre o mesmo pagava ~3,2KB de referência sem usar.
#   full ..... (default) nada muda — ausência da chave é idêntica byte a byte
#   standard . sem `## Rotas`: rotas mapeiam frase→workflow, e quem já tem jeito
#              de trabalhar assentado re-deriva (o catálogo está no maestro --help)
#   lean ..... sem rotas, heurísticas e roster — TROCA declarada pelo dono do
#              projeto: menos contexto, roteamento mais burro
# Nada some em silêncio: tier ≠ full acrescenta UMA linha ao cabeçalho (que nunca
# trunca) dizendo o que ficou de fora e onde está o texto completo — o mesmo
# princípio do `no-stable` (E19) e do `direção: nenhuma` (E22). Valor inválido
# degrada para full E é dito na linha; nunca derruba a sessão.
# O corte roda ANTES do laço de orçamento: escolher tier é escolher o que cabe.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
if ! source "$SCRIPT_DIR/lib/common.sh" 2>/dev/null; then
  exit 0
fi
maestro_killswitch
# E19/S-1901 — auto-update. Lib ausente/ilegível → sessão segue sem checagem.
UPDATE_LIB_OK=0
if [[ -r "$SCRIPT_DIR/lib/update-check.sh" ]]; then
  # shellcheck source=lib/update-check.sh
  source "$SCRIPT_DIR/lib/update-check.sh" 2>/dev/null && UPDATE_LIB_OK=1 || UPDATE_LIB_OK=0
fi

# LC_ALL=C dá semântica de BYTE para ${#s} e ${s:0:n} — o orçamento do API_SPEC
# é em bytes e o conteúdo é pt-BR (multibyte). Todo corte acontece em fronteira
# de '\n' ou ' ' (ASCII), então nenhum caractere UTF-8 é partido ao meio.
export LC_ALL=C LANG=C

REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ROUTING_TABLE="${MAESTRO_ROUTING_TABLE:-$REPO_DIR/config/routing-table.yaml}"
AGENTS_DIR="${MAESTRO_AGENTS_DIR:-$REPO_DIR/agents}"
PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$PWD}"
PROFILE_FILE="$PROJECT_DIR/.maestro.yaml"

BUDGET="${MAESTRO_INJECTION_BUDGET:-8000}"
[[ "$BUDGET" =~ ^[0-9]{1,7}$ ]] || BUDGET=8000

MARK=$'… (truncado pelo orçamento de injeção)\n'

# Denylist de autoproteção (ADR-003 v1.1). Só entra em cena se o YAML estiver
# ilegível/corrompido: perder a denylist é pior do que uma política levemente
# desatualizada, então ela tem default embutido — a allowlist não tem (allowlist
# vazia só torna o gate mais rigoroso, denylist vazia abriria o próprio Maestro).
DENY_FALLBACK=".claude/ .github/workflows/"
# lib/ nasce DENYLISTED (E24 Lote 0, decisão A do supervisor): os módulos do
# split de bin/maestro vão nascer aí, e sem isto ~85% do CLI bash migraria
# para uma zona sem a autoproteção do ADR-003 v1.2 — vencida por mudança de
# endereço, não por remoção. config/routing-table.yaml continua sendo a fonte
# viva (self_paths); este fallback só entra quando ela falta/vem parcial.
SELF_FALLBACK="agents/ bin/ src/ hooks/ lib/ config/routing-table.yaml .claude-plugin/"

warn() { printf 'maestro: session-start: %s\n' "$1" >&2 || :; }

# ---------------------------------------------------------------------------
# 1. session_id — vem do JSON do Claude Code no stdin.
# Regex bash primeiro (zero fork, cobre o payload real), jq como reforço.
# Nunca trava e nunca falha: stdin ausente/tty/lixo → 'desconhecido'.
# ---------------------------------------------------------------------------
SESSION_ID="desconhecido"
SESSION_ID_OK=0
read_session_id() {
  local raw="" sid=""
  if [[ ! -t 0 ]]; then
    # -N limita o consumo; -t evita ficar pendurado num stdin que nunca fecha.
    read -r -t 2 -N 262144 raw || :
  fi
  if [[ -n "$raw" ]] && [[ "$raw" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]{1,64})\" ]]; then
    sid="${BASH_REMATCH[1]}"
  elif [[ -n "$raw" ]] && command -v jq >/dev/null 2>&1; then
    sid=$(printf '%s' "$raw" | jq -r '.session_id // empty' 2>/dev/null) || sid=""
  fi
  [[ "$sid" =~ ^[A-Za-z0-9_-]{1,64}$ ]] || sid="${CLAUDE_SESSION_ID:-}"
  if [[ "$sid" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
    SESSION_ID="$sid"
    SESSION_ID_OK=1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# 2. routing-table.yaml — subconjunto necessário extraído com awk (bash puro,
# sem Bun). Formato fixo e simples (DATA_MODEL §1): listas inline `[a, b, c]`.
# NADA que sai daqui é avaliado: cada token passa por regex antes de virar valor
# no gate-policy.sh — que o GATE vai *sourcear*.
# ---------------------------------------------------------------------------
GATE_MODE=""; ALLOW_EXT=""; ALLOW_EXT_SERVICO=""; ALLOW_PATHS=""; DENY_PATHS=""; DENY_SELF=""
HEURISTICS=""; ROUTES=""; WORKFLOWS=""; BINDINGS=""
GATE_PLAN_WFS=""; GATE_SHIP_WFS=""; GATE_DOMAIN_WFS=""

yaml_inline_list() { # yaml_inline_list "[a, b, c]" <regex-de-token>
  local s="${1:-}" re="${2:-}" out="" tok
  s="${s#*[}"; s="${s%%]*}"
  local IFS=','
  for tok in $s; do
    tok="${tok#"${tok%%[![:space:]]*}"}"
    tok="${tok%"${tok##*[![:space:]]}"}"
    tok="${tok%\"}"; tok="${tok#\"}"; tok="${tok%\'}"; tok="${tok#\'}"
    [[ -n "$tok" ]] || continue
    [[ "$tok" =~ $re ]] || { warn "token descartado da routing table (não passou na validação)"; continue; }
    out="$out $tok"
  done
  printf '%s' "${out# }"
}

# bind_add "<step> <alvo> [<alvo>]" — S-401. Mesmo contrato do yaml_inline_list:
# nada entra na injeção sem passar por regex. Alvo malformado é DESCARTADO com
# aviso (nunca mutilado), e um step sem alvo válido simplesmente não aparece —
# quem grita sobre binding faltando é o `maestro doctor`, não a sessão.
bind_add() {
  local raw="${1:-}" step rest tok out=""
  step="${raw%% *}"; rest="${raw#* }"
  [[ -n "$step" && "$rest" != "$raw" ]] || return 0
  [[ "$step" =~ ^[a-z][a-z0-9-]{0,31}$ ]] \
    || { warn "step com nome inválido no bloco bindings (descartado)"; return 0; }
  for tok in $rest; do
    [[ "$tok" =~ ^(skill|agent|native):[A-Za-z0-9][A-Za-z0-9._-]{0,47}$ ]] \
      || { warn "binding de '$step' descartado (fora de skill:|agent:|native:)"; continue; }
    out+="${out:+ + }$tok"
  done
  [[ -n "$out" ]] || return 0
  BINDINGS+="- $step → $out"$'\n'
  return 0
}

# Gates humanos (S-501): quais workflows declaram `gate: plan` / `gate: ship`.
# Derivado das linhas de workflow já parseadas — o YAML continua sendo a fonte
# única; aqui só se decide o texto da pergunta.
collect_gates() {
  local line name g
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    line="${line#- }"
    name="${line%%:*}"
    [[ "$name" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || continue
    [[ "$line" =~ gate:[[:space:]]*([a-z-]{1,16}) ]] || continue
    g="${BASH_REMATCH[1]}"
    case "$g" in
      plan) GATE_PLAN_WFS+="$name, " ;;
      ship) GATE_SHIP_WFS+="$name, " ;;
      domain) GATE_DOMAIN_WFS+="$name, " ;;   # E28: diretoria por domínio
    esac
  done <<<"$WORKFLOWS"
  GATE_PLAN_WFS="${GATE_PLAN_WFS%, }"; GATE_SHIP_WFS="${GATE_SHIP_WFS%, }"; GATE_DOMAIN_WFS="${GATE_DOMAIN_WFS%, }"
  return 0
}

# E28 — `domains.<d>.paths` viram UMA ERE por domínio no gate-policy.sh, para o
# pre-tool-gate casar o caminho editado sem ler YAML no hot path. Mesma semântica
# do `globToRegExp` do decide (src/cli.ts), para os dois nunca divergirem: `**/` =
# zero ou mais diretórios, `/**` final = o diretório e tudo abaixo, `*` e `?` não
# atravessam `/`, padrão sem `/` casa o nome do arquivo, sem diferença de caixa
# (a ERE sai em minúsculas e o gate compara com o caminho em minúsculas). Token
# fora de [A-Za-z0-9._*?/-] é descartado com aviso — nada vira regex sem regex.
DOM_RE_SECURITY=""; DOM_RE_INFRASTRUCTURE=""
glob_to_ere() { # <glob> → publica em $_ere (substituição, sem laço por caractere)
  local g="${1,,}" pre=""
  [[ "$g" == */* ]] || pre="(.*/)?"
  g="${g//./\\.}"
  [[ "$g" == */\*\* ]] && g="${g%/\*\*}"$'\x03'
  g="${g//\*\*\//$'\x01'}"
  g="${g//\*\*/$'\x02'}"
  g="${g//\*/[^/]*}"
  g="${g//\?/[^/]}"
  g="${g//$'\x01'/(.*/)?}"
  g="${g//$'\x02'/.*}"
  g="${g//$'\x03'/(/.*)?}"
  _ere="$pre$g"
}
dom_paths_add() { # "<domínio><TAB>[globs]" — sem subshell (2 forks custavam ~5ms por sessão)
  local d="${1%%$'\t'*}" s="${1#*$'\t'}" tok re="" _ere=""
  local - IFS=','
  set -f   # glob da tabela é dado, nunca expansão de arquivo (`local -` restaura)
  s="${s#*[}"; s="${s%%]*}"
  for tok in $s; do
    tok="${tok#"${tok%%[![:space:]]*}"}"; tok="${tok%"${tok##*[![:space:]]}"}"
    tok="${tok%\"}"; tok="${tok#\"}"; tok="${tok%\'}"; tok="${tok#\'}"
    [[ -n "$tok" ]] || continue
    [[ "$tok" =~ ^[A-Za-z0-9._*?/-]{1,64}$ ]] || { warn "glob de domains descartado (não passou na validação)"; continue; }
    glob_to_ere "$tok"
    re+="${re:+|}$_ere"
  done
  [[ -n "$re" ]] || return 0
  case "$d" in
    security)       DOM_RE_SECURITY="^($re)\$" ;;
    infrastructure) DOM_RE_INFRASTRUCTURE="^($re)\$" ;;
  esac
  return 0
}

_rt_awk() { # awk do routing table: emite KEY<TAB>valor por seção (arg 1 = arquivo)
  awk '
    function clean(s) { sub(/[ \t]*#.*$/, "", s); gsub(/\t/, " ", s); gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function tidy(s)  { gsub(/\t/, " ", s); gsub(/[{}]/, "", s); gsub(/  +/, " ", s); gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    /^[^ \t#]/ {
      ingate   = ($0 ~ /^gate:[ \t]*(#.*)?$/)                 ? 1 : 0
      inheur   = ($0 ~ /^execution_heuristics:[ \t]*(#.*)?$/) ? 1 : 0
      inroutes = ($0 ~ /^routes:[ \t]*(#.*)?$/)               ? 1 : 0
      inwf     = ($0 ~ /^workflows:[ \t]*(#.*)?$/)            ? 1 : 0
      inbind   = ($0 ~ /^bindings:[ \t]*(#.*)?$/)             ? 1 : 0
      indom    = ($0 ~ /^domains:[ \t]*(#.*)?$/)              ? 1 : 0
      sub_ = ""; dom = ""
      next
    }
    # E28: só os `paths` de cada domínio — o gate casa o caminho editado contra eles.
    indom == 1 {
      if ($0 ~ /^  (security|infrastructure):[ \t]*(#.*)?$/) { dom = $0; sub(/:.*/, "", dom); gsub(/[ \t]/, "", dom) }
      else if ($0 ~ /^  [^ \t#]/) { dom = "" }
      else if ($0 ~ /^    paths:/ && dom != "") { print "DOMPATHS\t" dom "\t" clean(substr($0, 11)) }
      next
    }
    inbind == 1 && /^[ \t]+[a-z][A-Za-z0-9_-]*:/ {
      v = $0; sub(/[ \t]*#.*$/, "", v)
      i = index(v, ":"); k = substr(v, 1, i - 1); r = substr(v, i + 1)
      gsub(/^[ \t]+|[ \t]+$/, "", k)
      gsub(/[][,]/, " ", r); r = tidy(r)
      if (k != "" && r != "") print "BIND\t" k " " r
      next
    }
    ingate == 1 {
      if      ($0 ~ /^  mode:/)        { print "MODE\t"        clean(substr($0, 8))  }
      else if ($0 ~ /^  allowlist:/)   { sub_ = "allow" }
      else if ($0 ~ /^  denylist:/)    { sub_ = "deny"  }
      else if ($0 ~ /^    extensions:/ && sub_ != "") { print sub_ "_EXT\t"   clean(substr($0, 16)) }
      else if ($0 ~ /^    servico_extensions:/ && sub_ == "allow") { print "allow_SEXT\t" clean(substr($0, 24)) }
      else if ($0 ~ /^    paths:/      && sub_ != "") { print sub_ "_PATHS\t" clean(substr($0, 11)) }
      else if ($0 ~ /^    self_paths:/ && sub_ != "") { print sub_ "_SELF\t"  clean(substr($0, 16)) }
      next
    }
    inheur == 1 && /^[ \t]+[^ \t#]/ {
      v = $0; sub(/^[ \t]*-[ \t]*/, "", v); gsub(/^"|"$/, "", v); v = tidy(v)
      if (v != "") print "HEUR\t" v
      next
    }
    inroutes == 1 && /^[ \t]+[^ \t#]/ {
      v = $0; sub(/^[ \t]*-[ \t]*/, "", v); v = tidy(v)
      if (v != "") print "ROUTE\t" v
      next
    }
    inwf == 1 && /^[ \t]+[A-Za-z0-9_-]+:/ {
      v = $0; sub(/[ \t]*#.*$/, "", v); v = tidy(v)
      # Maestro#79: fluxo `trigger: explicit` (explorar) não entra no catálogo
      # injetado — o roteador não escolhe o que não vê; só o pedido do dono o abre.
      if (v ~ /trigger:[ \t]*explicit/) next
      if (v != "") print "WORKFLOW\t" v
      next
    }
  ' "$1" 2>/dev/null
}

parse_routing_table() {
  [[ -f "$ROUTING_TABLE" && -r "$ROUTING_TABLE" ]] || { warn "routing table ilegível ou ausente"; return 1; }
  local key val
  while IFS=$'\t' read -r key val; do
    case "$key" in
      MODE)        GATE_MODE="$val" ;;
      allow_EXT)   ALLOW_EXT=$(yaml_inline_list "$val" '^\.[A-Za-z0-9]{1,12}$') ;;
      allow_SEXT)  ALLOW_EXT_SERVICO=$(yaml_inline_list "$val" '^\.[A-Za-z0-9]{1,12}$') ;;
      allow_PATHS) ALLOW_PATHS=$(yaml_inline_list "$val" '^[A-Za-z0-9._/-]{1,64}$') ;;
      deny_PATHS)  DENY_PATHS=$(yaml_inline_list "$val" '^[A-Za-z0-9._/-]{1,64}$') ;;
      deny_SELF)   DENY_SELF=$(yaml_inline_list "$val" '^[A-Za-z0-9._/-]{1,64}$') ;;
      HEUR)        HEURISTICS+="- $val"$'\n' ;;
      ROUTE)       ROUTES+="- $val"$'\n' ;;
      WORKFLOW)    WORKFLOWS+="- $val"$'\n' ;;
      BIND)        bind_add "$val" ;;
      DOMPATHS)    dom_paths_add "$val" ;;
    esac
  done < <(_rt_awk "$ROUTING_TABLE")
  return 0
}

# ---------------------------------------------------------------------------
# 3. Profile do projeto — $CLAUDE_PROJECT_DIR/.maestro.yaml (DATA_MODEL §2).
# Opcional: ausência não é erro, só significa "defaults globais".
# ---------------------------------------------------------------------------
P_PROJECT=""; P_LANGS=""; P_EXPERTS=""; P_PIPELINE=""; P_NOTES=""; P_DOCS=""
# E25/S-2502 — tier do preâmbulo. Default `full`: a chave ausente tem de produzir
# exatamente a injeção de sempre. P_PREAMBLE_BAD guarda o valor recusado (para a
# linha do cabeçalho) e vale como flag de "o .maestro.yaml está errado aqui".
P_PREAMBLE="full"; P_PREAMBLE_BAD=""
# `experts: []` (lista explicitamente vazia) é diferente de `experts` ausente:
# a primeira é uma decisão do projeto, a segunda é silêncio. Só o texto bruto
# distingue as duas, então o flag é levantado aqui, antes da normalização.
P_EXPERTS_EMPTY=0

parse_profile() {
  [[ -f "$PROFILE_FILE" && -r "$PROFILE_FILE" ]] || return 0
  local key val
  while IFS=$'\t' read -r key val; do
    case "$key" in
      PROJECT)  [[ "$val" =~ ^[A-Za-z0-9._-]{1,48}$ ]] && P_PROJECT="$val" ;;
      PIPELINE) [[ "$val" =~ ^[A-Za-z0-9._-]{1,32}$ ]] && P_PIPELINE="$val" ;;
      LANGS)    P_LANGS=$(yaml_inline_list "$val" '^[A-Za-z0-9+._-]{1,24}$') ;;
      EXPERTS)  [[ "$val" =~ ^\[[[:space:]]*\]$ ]] && P_EXPERTS_EMPTY=1
                P_EXPERTS=$(yaml_inline_list "$val" '^[a-z0-9-]{1,40}$') ;;
      NOTES)    P_NOTES="$val" ;;
      DOCS)     P_DOCS=$(yaml_inline_list "$val" '^[A-Za-z0-9._/-]{1,80}$') ;;
      PREAMBLE) case "$val" in
                  # Limpa a acusação: com a chave repetida, vale o último valor —
                  # e o último sendo válido, não há o que acusar.
                  full|standard|lean) P_PREAMBLE="$val"; P_PREAMBLE_BAD="" ;;
                  "") ;;   # `preamble:` sem valor é silêncio, não escolha
                  # Só ecoa de volta o que é seguro ecoar; o resto vira '?'.
                  *) [[ "$val" =~ ^[A-Za-z0-9._-]{1,16}$ ]] && P_PREAMBLE_BAD="$val" || P_PREAMBLE_BAD="?" ;;
                esac ;;
    esac
  done < <(awk '
    # Aspa SIMPLES e CR entram junto com a dupla: `preamble: \047lean\047` é YAML
    # válido, e arquivo em CRLF é comum em repo que passou por Windows — sem isto o
    # valor não casa o enum e o projeto recebe full achando que pediu lean.
    function clean(s) { sub(/[ \t]*#.*$/, "", s); gsub(/\t/, " ", s); gsub(/\r/, "", s); gsub(/^[ \t]+|[ \t]+$/, "", s); gsub(/^["\047]|["\047]$/, "", s); return s }
    /^project:/   { print "PROJECT\t"  clean(substr($0, 9));  next }
    /^pipeline:/  { print "PIPELINE\t" clean(substr($0, 10)); next }
    /^languages:/ { print "LANGS\t"    clean(substr($0, 11)); next }
    /^experts:/   { print "EXPERTS\t"  clean(substr($0, 9));  next }
    /^docs:/      { print "DOCS\t"     clean(substr($0, 6));  next }
    /^preamble:/  { print "PREAMBLE\t" clean(substr($0, 10)); next }
    /^notes:/     { v = substr($0, 7); gsub(/\t/, " ", v); gsub(/^[ \t]+|[ \t]+$/, "", v); gsub(/^"|"$/, "", v); print "NOTES\t" v; next }
  ' "$PROFILE_FILE" 2>/dev/null)

  # `notes` é texto livre do usuário: tira o que quebraria o bloco ou o shell.
  if [[ -n "$P_NOTES" ]]; then
    P_NOTES="${P_NOTES//[<>\"\\\`\$]/}"
    P_NOTES="${P_NOTES//$'\r'/}"
    if (( ${#P_NOTES} > 140 )); then
      P_NOTES="${P_NOTES:0:140}"
      P_NOTES="${P_NOTES% *}…"
    fi
  fi
  return 0
}

# ---------------------------------------------------------------------------
# 4. Índice do roster — agents/*.md (DATA_MODEL §5), filtrado pelo `experts:`
# do projeto (S-303 — semântica documentada no cabeçalho deste arquivo).
# Roster ausente/vazio degrada para um aviso de uma linha, nunca para um erro.
# Um único awk sobre todos os arquivos — N forks quebrariam o NFR de 100ms.
# ---------------------------------------------------------------------------
ROSTER=""            # linhas já filtradas, prontas para a injeção
ROSTER_COUNT=0       # agentes exibidos
ROSTER_TOTAL=0       # agentes lidos de agents/*.md (antes do filtro)
ROSTER_FILTERED=0    # omitidos pelo filtro `experts`
EXPERTS_KEEP=""      # experts declarados QUE existem no roster
EXPERTS_UNKNOWN=""   # experts declarados que não existem — avisados e ignorados
EXPERTS_APPLIED=0    # 1 = o filtro do .maestro.yaml valeu de fato
_roster_awk() { # awk do roster: nome<TAB>modelo<TAB>descrição por agente (args = arquivos)
  awk '
    function clean(s) { gsub(/\t/, " ", s); gsub(/^[ \t]+|[ \t]+$/, "", s); gsub(/^"|"$/, "", s); gsub(/[<>]/, "", s); return s }
    FNR == 1 { st = 0; nm = ""; md = ""; ds = ""; off = 0 }
    FNR == 1 && /^---[ \t]*$/ { st = 1; next }
    st == 1 && /^---[ \t]*$/ {
      if (nm != "" && !off) {
        if (length(ds) > 100) { ds = substr(ds, 1, 100); sub(/[^ ]*$/, "", ds); ds = ds "…" }
        print nm "\t" md "\t" ds
      }
      st = 2; next
    }
    st == 1 && /^name:/        { nm = clean(substr($0, 6));  next }
    st == 1 && /^model:/       { md = clean(substr($0, 7));  next }
    st == 1 && /^description:/ { ds = clean(substr($0, 13)); next }
    st == 1 && /^roster:[ \t]*false[ \t]*$/ { off = 1; next }   # ordem 042: sob demanda, fora da injeção
  ' "$@" 2>/dev/null
}

_roster_experts_filter() { # filtro do .maestro.yaml (S-303) sobre o roster lido (arg 1 = nomes, com espaços nas pontas)
  local all="$1" e
  if [[ -n "$P_EXPERTS" ]]; then
    for e in $P_EXPERTS; do
      if [[ "$all" == *" $e "* ]]; then
        [[ " $EXPERTS_KEEP " == *" $e "* ]] || EXPERTS_KEEP+="$e "
      else
        EXPERTS_UNKNOWN+="$e "
      fi
    done
    EXPERTS_KEEP="${EXPERTS_KEEP% }"; EXPERTS_UNKNOWN="${EXPERTS_UNKNOWN% }"
    [[ -n "$EXPERTS_UNKNOWN" ]] \
      && warn "experts do .maestro.yaml que não existem no roster, ignorado(s): ${EXPERTS_UNKNOWN// /, }"
    if [[ -n "$EXPERTS_KEEP" ]]; then
      EXPERTS_APPLIED=1
    else
      warn "nenhum expert declarado existe no roster; injetando o roster inteiro"
    fi
  elif (( P_EXPERTS_EMPTY == 1 )); then
    # `experts: []` é decisão explícita do projeto, não erro de digitação.
    EXPERTS_APPLIED=1
  fi
}

parse_roster() {
  [[ -d "$AGENTS_DIR" ]] || return 0
  local files=() nm md ds
  shopt -s nullglob
  files=("$AGENTS_DIR"/*.md)
  shopt -u nullglob
  (( ${#files[@]} > 0 )) || return 0

  # Lê o roster inteiro primeiro: sem o conjunto completo de nomes não dá para
  # dizer quais `experts` são inexistentes (e esse aviso é a metade acionável
  # da S-303 — um typo silencioso esconderia o agente sem explicar por quê).
  local names=() lines=()
  while IFS=$'\t' read -r nm md ds; do
    [[ "$nm" =~ ^[a-z0-9-]{1,40}$ ]] || continue
    [[ "$md" =~ ^(haiku|sonnet|opus)$ ]] || md="?"
    names+=("$nm")
    # Só nome + modelo. A DESCRIÇÃO é deliberadamente omitida: o Claude Code já
    # carrega a description de todo agents/*.md always-on (é ela o gate MoE), e
    # repeti-la aqui punha o roster duas vezes no contexto — 1163 dos 2466 bytes
    # da injeção eram redundância pura, medido com o plugin instalado. O modelo,
    # sim, é nosso: o harness não o expõe e ele É a decisão de tiering (ADR-004).
    # A NFR diz que o Maestro não pode causar o inchaço que combate.
    lines+=("- $nm ($md)")
  done < <(_roster_awk "${files[@]}")

  ROSTER_TOTAL=${#names[@]}
  (( ROSTER_TOTAL > 0 )) || return 0

  # --- filtro do .maestro.yaml (S-303) --------------------------------------
  _roster_experts_filter " ${names[*]} "
  local i

  for i in "${!names[@]}"; do
    if (( EXPERTS_APPLIED == 1 )) && [[ " $EXPERTS_KEEP " != *" ${names[i]} "* ]]; then
      ROSTER_FILTERED=$(( ROSTER_FILTERED + 1 ))
      continue
    fi
    ROSTER+="${lines[i]}"$'\n'
    ROSTER_COUNT=$(( ROSTER_COUNT + 1 ))
  done
  return 0
}

# ---------------------------------------------------------------------------
# issue #13 (ordem 004) — nem todo `.md` em .maestro/orders/ é ordem. Antes
# de considerar QUALQUER arquivo do diretório (zonas congeladas, contagem de
# pendentes), exige-se o carimbo mínimo: cabeçalho `<!-- maestro-order v1` +
# `id:` bem-formado, os dois dentro da janela de 20 linhas do cabeçalho (a
# mesma janela que já protegia `frozen:` do corpo escrito à mão). Sem isso,
# doc de rollback, rascunho ou cópia solta não vira ordem por acidente (caso
# Vitali: cutucão do supervisor 5x por um `.md` que nunca foi ordem).
# Pura bash (read + [[ =~ ]]) — ZERO fork extra por arquivo; o laço de
# contagem (build_and_emit) só tinha um grep por arquivo e continua tendo só
# isso. `absorbed_by` fica para a rodada B (issue #12): esta função não sabe
# dele.
_maestro_order_stamp_ok() { # <arquivo> → rc 0 se carimbo de ordem válido
  local f="$1" n=0 line hdr=0 idok=0
  while IFS= read -r line; do
    n=$(( n + 1 ))
    (( n > 20 )) && break
    [[ "$line" == '<!-- maestro-order v1'* ]] && hdr=1
    [[ "$line" =~ ^id:\ [0-9]{1,3}$ ]] && idok=1
  done < "$f" 2>/dev/null
  [[ $hdr -eq 1 && $idok -eq 1 ]]
}

# ---------------------------------------------------------------------------
# 5. Compilação da política do gate (CONTRATO §2). Escrita atômica (tmp + mv):
# o GATE nunca vê um arquivo pela metade.
# ---------------------------------------------------------------------------
GATE_MODE_EFFECTIVE="warn"
write_gate_policy() {
  local mode="$GATE_MODE" deny="$DENY_PATHS" self="$DENY_SELF"
  if [[ ! "$mode" =~ ^(warn|block)$ ]]; then
    [[ -n "$mode" ]] && warn "gate.mode inválido no YAML; assumindo 'warn'"
    mode="warn"
  fi
  if [[ -z "$deny" ]]; then
    warn "denylist.paths ausente/ilegível no YAML; usando a embutida"
    deny="$DENY_FALLBACK"
  fi
  if [[ -z "$self" ]]; then
    warn "denylist.self_paths ausente/ilegível no YAML; usando a autoproteção embutida"
    self="$SELF_FALLBACK"
  fi
  GATE_MODE_EFFECTIVE="$mode"

  maestro_ensure_dirs
  # E26/S-2601 — o caminho da política é o MESMO que o gate lê
  # (pre-tool-gate.sh: `${MAESTRO_GATE_POLICY:-$MAESTRO_HOME/gate-policy.sh}`). Enquanto
  # a escrita ignorava a variável, o arquivo era ÚNICO e global: abrir sessão no projeto
  # B sobrescrevia a política da sessão viva do projeto A — modo do gate, zonas
  # congeladas da ordem em execução e a raiz do plugin —, e A passava a ser policiada
  # pelas regras de B. Sem valor na env, o caminho é o de sempre; com valor, cada sessão
  # tem o seu, que é o que permite mais de um gerente na mesma máquina.
  # Caminho ABSOLUTO e sem espaço/quebra: valor torto degrada para o default em vez de
  # espalhar arquivo por aí — perfil de sessão é dado de ambiente, não contrato.
  local dst="$MAESTRO_HOME/gate-policy.sh"
  if [[ -n "${MAESTRO_GATE_POLICY:-}" ]]; then
    if [[ "$MAESTRO_GATE_POLICY" == /*/?* && "$MAESTRO_GATE_POLICY" != *[$' \t\n']* ]]; then
      dst="$MAESTRO_GATE_POLICY"
    else
      warn "MAESTRO_GATE_POLICY inválido (exige caminho absoluto sem espaço); usando o padrão"
    fi
  fi
  # O tmp é IRMÃO do destino: o mv atômico exige o mesmo sistema de arquivos. `${dst##*/}`
  # em vez de basename porque o session-start tem NFR de latência e não paga fork por isso.
  local tmp="${dst%/*}/.${dst##*/}.$$.tmp"
  [[ -d "${dst%/*}" ]] || mkdir -p "${dst%/*}" 2>/dev/null || {
    warn "não consigo criar ${dst%/*}; usando o padrão"
    dst="$MAESTRO_HOME/gate-policy.sh"; tmp="$MAESTRO_HOME/.gate-policy.$$.tmp"
  }
  {
    printf '# gerado por maestro session-start — nao editar\n'
    printf 'MAESTRO_GATE_MODE="%s"\n'        "$mode"
    printf 'MAESTRO_GATE_ALLOW_EXT="%s"\n'   "$ALLOW_EXT"
    printf 'MAESTRO_GATE_ALLOW_EXT_SERVICO="%s"\n' "$ALLOW_EXT_SERVICO"
    printf 'MAESTRO_GATE_ALLOW_PATHS="%s"\n' "$ALLOW_PATHS"
    printf 'MAESTRO_GATE_DENY_PATHS="%s"\n'  "$deny"
    printf 'MAESTRO_GATE_DENY_SELF="%s"\n'   "$self"
    # E15/S-1504 — frozen zones das work orders NÃO-aceitas do projeto (BMAD).
    # Compiladas AQUI (start, barato) para o gate não ler ordens no hot path.
    local _ofz="" _of _fz
    if [[ -d "$PROJECT_DIR/.maestro/orders" ]]; then
      shopt -s nullglob
      for _of in "$PROJECT_DIR/.maestro/orders"/*.md; do
        # issue #13: sem carimbo de ordem válido, o arquivo não é ordem — não
        # acumula frozen (caso Vitali). Checagem em bash puro, sem fork extra.
        _maestro_order_stamp_ok "$_of" || continue
        # issue #12 (ordem 004): ordem ABSORVIDA (por outra ordem ou pelo
        # main) é terminal igual a aceita — não tem trabalho próprio em
        # andamento, então também não deve continuar congelando zona. Mesmo
        # grep, zero fork a mais (era uma alternativa fixa; segue sendo uma).
        grep -qE '^(accepted_at|absorbed_by): ' "$_of" 2>/dev/null && continue
        # Janela = CABEÇALHO da ordem (20 linhas cobrem o carimbo cheio, com os
        # intent_version/intent_hash do E22) — nunca o corpo, onde `frozen:`
        # escrito à mão pelo humano não pode virar política de gate.
        _fz=$(awk -F': ' 'NR>20 { exit } $1 == "frozen" { print substr($0, 9); exit }' "$_of" 2>/dev/null)
        [[ -n "$_fz" ]] && _ofz+="${_ofz:+ }$_fz"
      done
      shopt -u nullglob
    fi
    _ofz="${_ofz//[^A-Za-z0-9._\/ -]/}"
    printf 'MAESTRO_GATE_ORDER_FROZEN="%s"\n' "$_ofz"
    # E28 — gatilhos de caminho dos domínios (ERE, aspas SIMPLES: o gate sourceia
    # este arquivo e `$`/`(` não podem expandir). glob_to_ere só emite
    # [a-z0-9._/()|?*^$\[\]-], nunca aspa simples.
    printf "MAESTRO_GATE_DOMAIN_SECURITY_RE='%s'\n"       "$DOM_RE_SECURITY"
    printf "MAESTRO_GATE_DOMAIN_INFRASTRUCTURE_RE='%s'\n" "$DOM_RE_INFRASTRUCTURE"
    printf 'MAESTRO_PLUGIN_ROOT="%s"\n'      "$REPO_DIR"
  } >"$tmp" 2>/dev/null || {
    rm -f "$tmp" 2>/dev/null || :
    warn "falha ao escrever gate-policy.sh (gate degrada para exit 0)"
    return 0
  }
  chmod 0644 "$tmp" 2>/dev/null || :
  mv -f "$tmp" "$dst" 2>/dev/null || {
    rm -f "$tmp" 2>/dev/null || :
    warn "falha ao publicar gate-policy.sh"
  }
  return 0
}

# ---------------------------------------------------------------------------
# 6. Limpeza de decision records expirados (TTL 4h) + rotação do log.
# maestro_record_valid é a fonte de verdade do TTL (expires_at, fallback mtime);
# maestro_rotate_log cuida do 10MB. Nada disso é reimplementado aqui.
# ---------------------------------------------------------------------------
cleanup_records() {
  maestro_ensure_dirs
  local f base sid
  shopt -s nullglob
  for f in "$MAESTRO_SESSIONS_DIR"/*.json; do
    base="${f##*/}"; sid="${base%.json}"
    maestro_record_valid "$sid" || rm -f "$f" 2>/dev/null || :
  done
  shopt -u nullglob
  maestro_rotate_log
  return 0
}

# ---------------------------------------------------------------------------
# 6b. E19/S-1901 — auto-update. Roda ANTES de ler tabela/roster: se o ff-only
# aplicar, o hook NOVO é re-executado (exec) e a sessão inteira nasce na versão
# nova — nada de session-start velho lendo YAML novo. O session_id vai por
# CLAUDE_SESSION_ID (o stdin já foi consumido; read_session_id aceita o env).
# MAESTRO_UPDATE_REEXEC=1 é a trava anti-loop: o hook re-executado não checa.
# Tudo aqui degrada: rede com timeout, falha silenciosa, rc sempre 0. O
# resultado fica em $MAESTRO_HOME/update-state para o doctor — silêncio na
# injeção NUNCA quer dizer "atualizado".
# ---------------------------------------------------------------------------
UPDATE_NOTICE=""
update_notice_for_state() { # → UPDATE_NOTICE (uma linha, sem caminho)
  # `no-stable` (E23c: canal stable, tag ainda não empurrada pela CI) e `failed`
  # não geram linha: a sessão não tem o que fazer com isso. O estado fica no
  # update-state e o doctor é quem cobra.
  case "$UPD_STATE" in
    no-stable)
      # E23c: canal stable sem a tag no origin = auto-update PARADO. Silêncio
      # aqui seria a staleness muda que o update-check existe para fechar.
      UPDATE_NOTICE="atualização: canal stable, e o origin ainda não tem a tag 'stable' — auto-update parado; maestro upgrade --channel main pega o topo" ;;
    available)
      (( UPD_SNOOZED == 1 )) && return 0
      UPDATE_NOTICE="atualização: v$UPD_LOCAL → v$UPD_REMOTE_VER ($UPD_BEHIND commit(s) no origin) — maestro upgrade aplica; --snooze adia" ;;
    blocked)
      case "$UPD_REASON" in
        ahead) UPDATE_NOTICE="atualização: v$UPD_REMOTE_VER no origin, mas esta árvore está à frente — máquina de desenvolvimento: push, não pull" ;;
        dirty) UPDATE_NOTICE="atualização: v$UPD_REMOTE_VER no origin, mas esta árvore está suja — máquina de desenvolvimento: push, não pull" ;;
        *) UPDATE_NOTICE="atualização: v$UPD_REMOTE_VER no origin, merge bloqueado ($UPD_REASON) — maestro upgrade explica" ;;
      esac ;;
  esac
  return 0
}

update_step() {
  if [[ "${MAESTRO_UPDATE_REEXEC:-0}" == "1" ]]; then
    local from="${MAESTRO_UPDATED_FROM:-?}" to="${MAESTRO_UPDATED_TO:-?}"
    [[ "$from" =~ ^[0-9][0-9.]{0,15}$ ]] || from="?"
    [[ "$to"   =~ ^[0-9][0-9.]{0,15}$ ]] || to="?"
    UPDATE_NOTICE="atualizado agora: v$from → v$to (hooks e CLI novos valem desde esta sessão; maestro upgrade --rollback desfaz)"
    return 0
  fi
  (( UPDATE_LIB_OK == 1 )) || return 0
  maestro_update_check || return 0
  if [[ "$UPD_STATE" == "available" && "$UPD_AUTO" == "1" ]] && maestro_update_apply; then
    log_event upgrade from="$UPD_FROM" to="$UPD_LOCAL" via=auto channel="${UPD_CHANNEL:-main}" || :
    local new_hook="$UPD_REPO/hooks/session-start.sh"
    if [[ -r "$new_hook" ]]; then
      MAESTRO_UPDATE_REEXEC=1 MAESTRO_UPDATED_FROM="$UPD_FROM" MAESTRO_UPDATED_TO="$UPD_LOCAL" \
        CLAUDE_SESSION_ID="$SESSION_ID" exec bash "$new_hook" </dev/null
      # exec falhou (raro): segue no hook velho, com o aviso.
    fi
    UPDATE_NOTICE="atualizado agora: v$UPD_FROM → v$UPD_LOCAL (hooks e CLI novos valem desde esta sessão; maestro upgrade --rollback desfaz)"
    return 0
  fi
  update_notice_for_state
  return 0
}

# ---------------------------------------------------------------------------
# 7. Montagem do bloco + orçamento de 8000 bytes.
# ---------------------------------------------------------------------------
build_and_emit() {
  local sec_head sec_instr sec_gate sec_bind sec_profile sec_project sec_routes sec_heur sec_roster sec_ethos sec_style sec_tail

  sec_head="<maestro-routing>"$'\n'
  # Versão derivada do manifesto, não literal: a string ficou em "v0.1" até o
  # plugin chegar em 1.0.0 e só apareceu ao instalar de verdade. sed em vez de jq
  # porque jq é opcional aqui e isto não pode falhar a sessão.
  local _ver
  _ver=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' \
           "$REPO_DIR/.claude-plugin/plugin.json" 2>/dev/null | head -1)
  [[ -n "$_ver" ]] && _ver=" v$_ver"
  sec_head+="Maestro${_ver} — roteamento MoE. Kill-switch: MAESTRO_OFF=1."$'\n'
  # E19: a linha de atualização mora no cabeçalho (nunca trunca) — é curta e é
  # instrução de ação; ausência de linha não é sinal de nada (o doctor é).
  [[ -n "$UPDATE_NOTICE" ]] && sec_head+="$UPDATE_NOTICE"$'\n'
  if (( SESSION_ID_OK == 1 )); then
    sec_head+="session_id: $SESSION_ID"$'\n'
  else
    sec_head+="session_id: $SESSION_ID (não veio no stdin do hook — confirme o id real antes de registrar)"$'\n'
  fi

  sec_instr=$'\n'"INSTRUÇÃO CANÔNICA — antes de editar código nesta sessão, registre a decisão:"$'\n'
  sec_instr+="  maestro decide --session $SESSION_ID --workflow <fix|feature|refactor|ship|audit|verify|codereview|custom> --mode <direct|subagent|multi> [--agents a,b] [--reason \"por quê\"]"$'\n'
  # ROUTING_EVAL R10: sem esta linha, dois juízes independentes leram "agentes" como
  # "todo o elenco do workflow" e incluíram revisor/qa por serem steps — o que polui
  # a métrica de tiering (ADR-004) e o edits_per_decision (ADR-008).
  sec_instr+="  --agents = quem executa o trabalho principal. Num workflow de vários steps, o revisor e o qa dos steps finais são implícitos e não entram; num workflow cujo único step é review ou qa, eles SÃO o executor e entram."$'\n'
  sec_instr+="Sem decision record válido, o gate registra aviso em toda edição (gate.mode: $GATE_MODE_EFFECTIVE)."$'\n'
  # E25/S-2502 — decidir NÃO construir é desfecho, e desfecho não registrado não
  # existe: sem esta linha ninguém digita o verbo, e o descarte volta daqui a três
  # semanas como ideia nova, sem o porquê que já tinha sido pago.
  sec_instr+="Decidir NÃO fazer também é desfecho: maestro outcome --session $SESSION_ID killed --reason \"por quê\" — descarte sem registro volta como ideia nova."$'\n'

  # S-501 — gate humano. Duas linhas no máximo: quem aprova está no telefone,
  # então a instrução precisa caber num olhar e a pergunta ser de uma palavra.
  sec_gate=""
  if [[ -n "$GATE_PLAN_WFS$GATE_SHIP_WFS$GATE_DOMAIN_WFS" ]]; then
    sec_gate=$'\n'"## Gates humanos — PARE, pergunte e espere resposta explícita."$'\n'
    [[ -n "$GATE_PLAN_WFS" ]] && sec_gate+="- gate plan ($GATE_PLAN_WFS): entre em plan mode, plano em ≤10 linhas, pergunte \"Aprovo o plano? (aprovo | ajusta: …)\" — nenhuma edição de código antes do aprovo; o plano cita a direção (INTENT vN, seção) — sem direção, diga que não há."$'\n'
    # E28 — gate domain: o plano não espera humano; o pedido ao diretor do
    # domínio nasce no decide, por regra (domains: da routing table), e o decide
    # diz o que fazer. Mais curto que o bullet do plan: paga a linha do `infra`
    # no roster sem subir o RATCHET.
    [[ -n "$GATE_DOMAIN_WFS" ]] && sec_gate+="- gate domain ($GATE_DOMAIN_WFS): plano segue sem humano; approach (pendente não vale) cita a direção (INTENT vN, seção) — sem direção, diga que não há. Alvos em --targets; tocou domínio: o decide abre o pedido ao diretor; timeout não aprova."$'\n'
    # `pendente vale` só existe no gate plan: no gate domain o decide recusa
    # approach pendente e o conduct recusa --approach (E28).
    sec_gate+="- pedido de aprovação REGIDO: essencia (o que é) · impacto (o que representa) · approach (como) — partitura técnica só sob demanda; registre com maestro decide --brief \"essencia: ...; impacto: ...; approach: ...\"${GATE_PLAN_WFS:+ (gate plan: pendente vale; atualize com maestro conduct --approach)}."$'\n'
    [[ -n "$GATE_SHIP_WFS" ]] && sec_gate+="- gate ship ($GATE_SHIP_WFS): liste em ≤5 linhas o que vai sair e pergunte \"Shipo agora? (shipa | espera)\" — sem resposta, não shipa."$'\n'
    # S-708 — diretriz Spock (Capitão, 2026-08-18), revista em 23/10 (adendo do
    # radar #03, item 5): a alçada copiada aqui envelheceu (dizia que deploy de
    # teste flui; desde a v67 do INTENT, deploy em qualquer ambiente parte de ordem
    # do Capitão). A linha aponta para a matriz "Quem decide" em vez de copiá-la, e
    # sem versão, para não envelhecer de novo.
    sec_gate+="- Diretriz Spock: os gates valem para risco catastrófico/quase irreversível; quem decide o quê é a matriz \"Quem decide\" do INTENT do sistema em vigor (~/dev/spock/.maestro/INTENT.md). Em RAD privado com a onda VERIFICADA (testes/evidência), commit, push em branch e PR/draft fluem sem pergunta — registre a decisão e siga; deploy, rollback e release, em qualquer ambiente, só com ordem do Capitão."$'\n'
    # Ordem 029 — a linha canônica do gatilho da 025 passa a ser ENSINADA.
    # Causa raiz medida: `[spock] aguardando:` vivia no INTENT, nas ordens 020/025,
    # nos testes e nos evals — e NUNCA na injeção. O gerente era cobrado por uma
    # string que ninguém lhe entregava, e produzia a paráfrase óbvia ("Aguardo de
    # você:"), que o gate-report não casava. Contrato que não chega a quem deve
    # cumpri-lo não é contrato: é expectativa.
    # CONDICIONAL ao socket da Ponte, pelo mesmo motivo do papercuts (ordem 026):
    # máquina sem Ponte não paga byte por um mecanismo que não tem como disparar.
    # `-e` num caminho de socket é um stat — o caminho quente não sente.
    if [[ -e "${PONTE_MCP_SOCKET:-$HOME/.ponte/mcp.sock}" ]]; then
      sec_gate+="- Perguntar ao Diretor: termine a rodada com \`[spock] aguardando: <pergunta>\` — SÓ essa linha aciona a Ponte, paráfrase não."$'\n'
    fi
  fi

  # S-401 — o step deixa de ser palavra solta.
  sec_bind=""
  if [[ -n "$BINDINGS" ]]; then
    sec_bind=$'\n'"## Bindings (step → o que roda; \"a + b\" = método + quem executa). Siga o binding."$'\n'"$BINDINGS"
  fi

  sec_profile=""
  if [[ -n "$P_PROJECT$P_LANGS$P_EXPERTS$P_PIPELINE$P_NOTES" ]] || (( P_EXPERTS_EMPTY == 1 )); then
    sec_profile=$'\n'"## Profile do projeto (.maestro.yaml)"$'\n'
    [[ -n "$P_PROJECT"  ]] && sec_profile+="projeto: $P_PROJECT"$'\n'
    [[ -n "$P_LANGS"    ]] && sec_profile+="linguagens: ${P_LANGS// /, }"$'\n'
    [[ -n "$P_PIPELINE" ]] && sec_profile+="pipeline: $P_PIPELINE"$'\n'
    # O que sai aqui é o filtro EFETIVO, não o texto cru do YAML: o Claude só
    # deve ver como ativo o que realmente sobreviveu ao cruzamento com o roster.
    if (( EXPERTS_APPLIED == 1 )); then
      if [[ -n "$EXPERTS_KEEP" ]]; then
        sec_profile+="experts ativos: ${EXPERTS_KEEP// /, }"$'\n'
      else
        sec_profile+="experts ativos: nenhum (experts: [] declarado no projeto)"$'\n'
      fi
      [[ -n "$EXPERTS_UNKNOWN" ]] \
        && sec_profile+="experts ignorados (fora do roster): ${EXPERTS_UNKNOWN// /, }"$'\n'
    elif [[ -n "$P_EXPERTS" ]]; then
      if (( ROSTER_TOTAL > 0 )); then
        sec_profile+="experts declarados: ${P_EXPERTS// /, } (nenhum existe no roster — filtro ignorado)"$'\n'
      else
        sec_profile+="experts ativos: ${P_EXPERTS// /, }"$'\n'
      fi
    fi
    [[ -n "$P_NOTES"    ]] && sec_profile+="nota: $P_NOTES"$'\n'
  fi

  # E8/S-802 — inteligência situacional: injeta a GARANTIA de que o estado
  # existe e está fresco, nunca o estado em si (orçamento + ADR-007). A leitura
  # do brief é UMA leitura de arquivo em vez de uma varredura do repo. Freshness
  # aqui é a barata (HEAD + idade); o veredito por conteúdo (wtree) é do CLI.
  # S-803 — a IA escreve a narrativa: o trilho só cobra a atualização.
  sec_project=$'\n'"## Projeto"$'\n'
  local brief_f="" b_line=""
  brief_f=$(maestro_brief_file "$PROJECT_DIR" 2>/dev/null) || brief_f=""
  if [[ -n "$brief_f" && -f "$brief_f" && -r "$brief_f" ]]; then
    local b_epoch="" b_head="" b_age="" b_cur=""
    eval "$(awk 'NR>8 || /^-->$/ { exit }
      /^epoch: / { v=substr($0,8); if (v ~ /^[0-9]+$/) print "b_epoch=" v }
      /^head: /  { v=substr($0,7); if (v ~ /^([0-9a-f]{40}|none)$/) print "b_head=\047" v "\047" }' \
      "$brief_f" 2>/dev/null)" 2>/dev/null || :
    if [[ "$b_epoch" =~ ^[0-9]+$ ]]; then
      local _d=$(( $(maestro_now_epoch) - b_epoch ))
      if   (( _d < 0 ));     then b_age="?"
      elif (( _d < 3600 ));  then b_age="$(( _d / 60 ))min"
      elif (( _d < 86400 )); then b_age="$(( _d / 3600 ))h"
      else                        b_age="$(( _d / 86400 ))d"; fi
    fi
    if [[ -z "$b_epoch" && -z "$b_head" ]]; then
      b_line="brief: presente, carimbo ilegível → leia $brief_f e regrave (maestro brief --write)"
    else
      b_cur=$(git -C "$PROJECT_DIR" rev-parse HEAD 2>/dev/null) || b_cur=""
      if [[ -n "$b_cur" && "$b_head" == "$b_cur" ]]; then
        b_line="brief: FRESCO (${b_age:-?}, HEAD ${b_cur:0:7}) → leia $brief_f ANTES de varrer o repo"
      elif [[ -n "$b_cur" && -n "$b_head" && "$b_head" != "none" ]]; then
        local _n; _n=$(git -C "$PROJECT_DIR" rev-list --count "$b_head..$b_cur" 2>/dev/null) || _n=""
        [[ "$_n" =~ ^[0-9]+$ ]] || _n="?"
        b_line="brief: STALE ($_n commit(s) atrás, escrito ${b_age:-?}) → $brief_f dá o contexto; o git dá a verdade"
      else
        b_line="brief: escrito ${b_age:-?} (sem git para conferir) → leia $brief_f"
      fi
    fi
  fi
  [[ -n "$b_line" ]] && sec_project+="$b_line"$'\n'
  # E11 — grafo graphify: aponta e diz a idade; grafo velho NUNCA vira "consulte"
  local g_state g_word g_num
  g_state=$(maestro_graph_state "$PROJECT_DIR" 2>/dev/null) || g_state="absent"
  g_word="${g_state%% *}"; g_num="${g_state#* }"
  case "$g_word" in
    fresh)
      if (( g_num < 60 )); then g_num="${g_num}min"; else g_num="$(( g_num / 60 ))h"; fi
      sec_project+="grafo: FRESCO (${g_num}) → responda estrutura via graphify query ANTES de ler código"$'\n' ;;
    stale)
      sec_project+="grafo: STALE ($g_num commit(s) depois dele) → NÃO confie na estrutura; atualize com /graphify . --update"$'\n' ;;
    nogit)
      sec_project+="grafo: presente (sem git para conferir frescor) → graphify query com desconfiança"$'\n' ;;
  esac
  # E16/S-1603 — docs canônicos: contagem + a regra POSITIVA de citação
  # (pesquisa E16: tamanho/posição não movem aderência; conteúdo positivo move;
  # o reforço tardio fica no habit hook — decaimento intra-sessão é o efeito real)
  if [[ -n "$P_DOCS" ]]; then
    local _dn; _dn=$(grep -c . <<<"${P_DOCS// /$'\n'}" || true)
    sec_project+="docs canônicos: $_dn (maestro docs) → plano cita doc+seção; contrato mudou? emenda no MESMO changeset"$'\n'  
  fi
  # E22/S-2203 — direção versionada: a sessão sabe SOB QUAL direção trabalha.
  # Só awk sobre o carimbo (as 8 primeiras linhas): nada de sha256 no hot path —
  # o hash é assunto do CLI. Ausente/ilegível é FATO reportado, nunca silêncio:
  # trabalhar sem direção é legítimo, fingir que há direção não é.
  local _if="$PROJECT_DIR/.maestro/INTENT.md" _iv=""
  if [[ -f "$_if" && -r "$_if" ]]; then
    _iv=$(awk 'NR>20 || /^-->$/ { exit }
      /^version: / { v = substr($0, 10); if (v ~ /^[0-9]+$/) print v; exit }' "$_if" 2>/dev/null) || _iv=""
    if [[ -n "$_iv" ]]; then
      sec_project+="direção: INTENT v$_iv (.maestro/INTENT.md) → plano cita a seção da direção que serve"$'\n'
    else
      sec_project+="direção: INTENT sem carimbo → maestro intent --check"$'\n'
    fi
  else
    sec_project+="direção: nenhuma → maestro intent --init (E22)"$'\n'
  fi
  # E15/S-1503 — ordens de trabalho pendentes: a sessão descobre sozinha
  local _on=0 _ofl
  if [[ -d "$PROJECT_DIR/.maestro/orders" ]]; then
    shopt -s nullglob
    for _ofl in "$PROJECT_DIR/.maestro/orders"/*.md; do
      # issue #13: só carimbo de ordem válido conta como pendente — rollback,
      # rascunho e cópia solta não inflam a contagem nem o cutucão do
      # supervisor (caso Vitali: 5 cutucões por um .md que nunca foi ordem).
      _maestro_order_stamp_ok "$_ofl" || continue
      # issue #12 (ordem 004): absorvida é terminal — não conta como
      # pendente, mesmo motivo de accepted_at (o cutucão cobra aceite de
      # trabalho que a absorção já fechou em outro lugar).
      # ordem 013: adiada é SUSPENSA (não terminal, volta), mas trabalho que
      # ninguém abandonou não deve gerar cutucão de aceite pendente — mesmo
      # motivo, mesmo teste de exclusão.
      grep -qE '^(accepted_at|absorbed_by|deferred_by): ' "$_ofl" 2>/dev/null || _on=$(( _on + 1 ))
    done
    shopt -u nullglob
  fi
  (( _on > 0 )) && sec_project+="ordens: $_on pendente(s) neste projeto → maestro order --list (contrato, branch e prova exigida em cada uma)"$'\n'
  # ordem 026 — papercuts da MÁQUINA (falha de FERRAMENTA com conserto
  # conhecido). Vai CONTAGEM + ponteiro; NUNCA o conteúdo. Três razões, nesta
  # ordem: (a) o arquivo cresce a cada papercut e a injeção tem teto de 8000B
  # que o INTENT v3 declara intocável — cinquenta papercuts não cabem, e uma
  # linha que cresce com o arquivo mata o orçamento sozinha; (b) a contagem tem
  # tamanho O(1) em DÍGITOS, então o papercut nº 50 custa o mesmo que o nº 5 e a
  # injeção nunca mais precisa ser renegociada por causa desta seção; (c)
  # ponteiro sozinho não puxa ninguém — "5" é o que diz que o arquivo está VIVO
  # e vale a leitura. Mesmo princípio do brief (E8/S-802) e do INTENT (E22): a
  # injeção carrega a GARANTIA de que o estado existe, e o gerente lê sob
  # demanda, que aqui é exatamente quando a ferramenta falha.
  # BOOTSTRAP de máquina vazia (decisão do diretor, 2026-09-18, revendo a recusa
  # por preço da primeira rodada): registro vazio NÃO fica mudo. A recusa
  # original valia contra "papercuts: 0" como custo puro; o diretor decidiu que
  # máquina nova é justamente onde o gerente mais precisa saber que o mecanismo
  # existe — e onde hoje ele não descobre por caminho nenhum, porque o único
  # anúncio é a própria linha que só nasce depois do primeiro registro. Então a
  # linha vazia carrega SÓ o que serve a quem não tem o que ler: o nome, o
  # GATILHO e o verbo. Sem ponteiro (não há o que ler) e sem o "leia ANTES de
  # investigar" (não há o que consultar) — 80B contra os 135B da linha cheia.
  # A gramática é a MESMA nos dois estados ("papercuts: <n> → …"): quando o
  # número sair de 0 para 7, o gerente já sabe o que ele conta.
  # Ilegível é o único caso que segue MUDO: dizer "0" para um arquivo que existe
  # e não se consegue ler seria mentir a contagem, e o Maestro não finge estado
  # (mesma regra do `direção: nenhuma` no E22 e do `no-stable` no E19).
  maestro_set_papercuts_file || :
  local _pcf="$_maestro_papercuts_file" _pcn=0 _pci=0 _pcl="" _pcp="" _pcmute=0
  [[ -f "$_pcf" && ! -r "$_pcf" ]] && _pcmute=1
  if [[ -f "$_pcf" && -r "$_pcf" ]]; then
    # Laço builtin, zero fork (grep -c custaria um), com teto de linhas para que
    # um arquivo patológico não entre no caminho quente do session-start.
    while IFS= read -r _pcl && (( _pci < 2000 )); do
      _pci=$(( _pci + 1 ))
      # Glob, não regex: `{1,N}` em bash é ~O(N²) (issue #42) e aqui roda por linha.
      if [[ "$_pcl" == [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]" · "* ]]; then
        _pcn=$(( _pcn + 1 ))
      fi
    done < "$_pcf"
  fi
  if (( _pcn > 0 )); then
    # `~/` em vez do home literal: mais curto (o orçamento é em bytes) E não
    # imprime a topologia da máquina. MAESTRO_HOME fora do padrão sai inteiro.
    _pcp="$_pcf"
    [[ -n "${HOME:-}" && "$_pcp" == "$HOME/"* ]] && _pcp="~/${_pcp#"$HOME/"}"
    sec_project+="papercuts: $_pcn ($_pcp) → ferramenta falhou estranho: leia ANTES de investigar; conserto novo: maestro papercut --add"$'\n'
  elif (( _pcmute == 0 )); then
    sec_project+="papercuts: 0 → consertou falha estranha de FERRAMENTA? maestro papercut --add"$'\n'
  fi
  sec_project+="Ao fechar trabalho, atualize o brief: maestro brief --write --session $SESSION_ID (em curso · decisões abertas · próximo passo)"$'\n' 

  sec_routes=""
  if [[ -n "$ROUTES$WORKFLOWS" ]]; then
    sec_routes=$'\n'"## Rotas (intenção → workflow) e workflows"$'\n'"$ROUTES$WORKFLOWS"
  fi

  sec_heur=""
  if [[ -n "$HEURISTICS" ]]; then
    sec_heur=$'\n'"## Heurísticas de execução"$'\n'"$HEURISTICS"
  fi

  sec_roster=$'\n'"## Roster — nome (modelo). A descrição de cada agente já está no contexto."$'\n'
  if (( ROSTER_COUNT > 0 )); then
    (( ROSTER_FILTERED > 0 )) \
      && sec_roster+="(filtrado por experts do .maestro.yaml: $ROSTER_COUNT de $ROSTER_TOTAL)"$'\n'
    sec_roster+="$ROSTER"
  elif (( ROSTER_TOTAL > 0 )); then
    sec_roster+="(nenhum agente ativo: experts do .maestro.yaml omitiu os $ROSTER_TOTAL do roster)"$'\n'
  else
    sec_roster+="(vazio — nenhum agents/*.md instalado; use os agentes nativos disponíveis)"$'\n'
  fi

  # S-707 — estilo de comunicação com o usuário (regra do Romulo, 2026-08-18;
  # base: Google developer documentation style guide adaptado para conversa).
  # Canônico em config/communication-style.md, versionado no plugin;
  # MAESTRO_STYLE_FILE é costura de teste. Ausente/ilegível → seção vazia
  # (degrada em silêncio, como as demais). head -c 2000 = teto de segurança:
  # arquivo inchado não pode devorar o orçamento das seções de ação.
  # S-709 — mote de execução (diretriz do Romulo, 2026-08-18): mesmo mecanismo
  # do estilo; cede DEPOIS do estilo (o mote pauta a qualidade da entrega).
  sec_ethos=""
  local ethos_file="${MAESTRO_ETHOS_FILE:-$REPO_DIR/config/execution-ethos.md}"
  if [[ -f "$ethos_file" && -r "$ethos_file" ]]; then
    local ethos_body
    ethos_body=$(head -c 2000 -- "$ethos_file" 2>/dev/null || true)
    [[ -n "$ethos_body" ]] && sec_ethos=$'\n'"## Mote de execução"$'\n'"$ethos_body"$'\n'
  fi

  sec_style=""
  local style_file="${MAESTRO_STYLE_FILE:-$REPO_DIR/config/communication-style.md}"
  if [[ -f "$style_file" && -r "$style_file" ]]; then
    local style_body
    style_body=$(head -c 2000 -- "$style_file" 2>/dev/null || true)
    [[ -n "$style_body" ]] && sec_style=$'\n'"## Estilo de comunicação com o usuário"$'\n'"$style_body"$'\n'
  fi

  # E25/S-2502 — tier do preâmbulo, ANTES do orçamento: o que o projeto dispensou
  # não deve nem disputar bytes com o que ele quer. A linha vai no cabeçalho, que
  # nunca trunca, porque ausência anunciada é fato; ausência muda é bug de
  # confiança (a sessão acharia que o Maestro não tem rotas nenhuma).
  if [[ -n "$P_PREAMBLE_BAD" ]]; then
    sec_head+="preâmbulo: valor inválido no .maestro.yaml ('$P_PREAMBLE_BAD') — usando full (full | standard | lean)"$'\n'
  fi
  # INTENT do posto v65, linha 1 (17/10): o run headless que a Ponte lança com a
  # capability ligada (PONTE_CAPABILITY_ORDEM=<NNN>) roda UMA ordem, sem humano na
  # conversa, e a ordem é o decision record (pre-tool-gate, passo 2b). Ele não usa o
  # catálogo de rotas, os gates humanos (plan mode trava um run sem humano), os
  # bindings, as heurísticas, o roster nem o estilo de conversa com o usuário, e a
  # instrução de `maestro decide` não vale para ele. Fica o que guia a ordem: cabeçalho,
  # profile, projeto (docs, direção, brief) e o mote. Vence o `preamble:` do projeto.
  if [[ "${PONTE_CAPABILITY_ORDEM:-}" =~ ^[0-9]{3}$ ]]; then
    P_PREAMBLE="run"
    sec_instr=$'\n'"ORDEM $PONTE_CAPABILITY_ORDEM COM CAPABILITY — a ordem é o decision record: não rode maestro decide."$'\n'
    sec_instr+="Você decide dentro da caixa (escopo da ordem, sem push, sem aceite). O que for negado vai no relato do run; o Diretor julga a entrega no fim."$'\n'
    sec_gate=""; sec_bind=""; sec_routes=""; sec_heur=""; sec_roster=""; sec_style=""
    sec_head+="preâmbulo: run (ordem $PONTE_CAPABILITY_ORDEM) — rotas, workflows, gates humanos, bindings, heurísticas, roster e estilo fora; o contrato é a ordem"$'\n'
  fi
  case "$P_PREAMBLE" in
    standard)
      sec_routes=""
      sec_head+="preâmbulo: standard — rotas e workflows fora (íntegros em config/routing-table.yaml; maestro --help lista os workflows)"$'\n' ;;
    lean)
      sec_routes=""; sec_heur=""; sec_roster=""
      sec_head+="preâmbulo: lean — rotas, workflows, heurísticas de execução e roster fora (config/routing-table.yaml e agents/ têm o texto íntegro); roteie com menos catálogo e pergunte quando a rota não for óbvia"$'\n' ;;
  esac

  # Orçamento: head/instr/tail são intocáveis (session_id e instrução canônica).
  # O resto cede na ordem do API_SPEC (heurísticas → roster) e, como rede de
  # segurança além da spec, rotas → profile → bindings → gates: uma routing
  # table gigante estoura 8000 bytes sozinha, e o teto vale SEMPRE.
  # Gates e bindings são os últimos a ceder (= primeiros no laço) porque são
  # instrução de ação; rotas e roster são material de referência.
  sec_tail="</maestro-routing>"$'\n'
  local fixed=$(( ${#sec_head} + ${#sec_instr} + ${#sec_tail} ))
  local remaining=$(( BUDGET - fixed ))
  (( remaining < 0 )) && remaining=0

  local name cur allowed cut
  for name in sec_gate sec_bind sec_profile sec_project sec_routes sec_roster sec_heur sec_ethos sec_style; do
    cur="${!name}"
    [[ -n "$cur" ]] || continue
    if (( ${#cur} <= remaining )); then
      remaining=$(( remaining - ${#cur} ))
      continue
    fi
    allowed=$(( remaining - ${#MARK} ))
    if (( allowed <= 0 )); then
      printf -v "$name" '%s' ""
    else
      cut="${cur:0:allowed}"
      if [[ "$cut" != *$'\n'* ]]; then
        printf -v "$name" '%s' ""
      else
        cut="${cut%$'\n'*}"   # descarta a linha parcial: corte em fronteira ASCII
        printf -v "$name" '%s' "$cut"$'\n'"$MARK"
      fi
    fi
    remaining=0
  done

  local out="$sec_head$sec_instr$sec_gate$sec_bind$sec_profile$sec_project$sec_routes$sec_heur$sec_roster$sec_ethos$sec_style$sec_tail"
  # Cinto e suspensório: o teto vale mesmo com env exótica ou seção inesperada.
  # MAS o corte cego para no NÚCLEO (head + instrução canônica + fechamento): o
  # API_SPEC §1 diz que a instrução canônica e o session_id nunca truncam, e
  # entregar meia instrução é pior que estourar um teto — o modelo aprenderia um
  # comando inválido. Se nem o núcleo cabe, emite o núcleo e avisa que estourou.
  if (( ${#out} > BUDGET )); then
    local core="$sec_head$sec_instr$sec_tail"
    if (( ${#core} >= BUDGET )); then
      out="$core"
      warn "orçamento de $BUDGET bytes menor que o núcleo (${#core} B): núcleo preservado, teto estourado de propósito"
    else
      out="${out:0:BUDGET}"
      warn "injeção truncada no limite duro de $BUDGET bytes"
    fi
  fi
  printf '%s' "$out"
  return 0
}

main() {
  read_session_id   || :
  update_step       || :   # E19: pode exec o hook novo; nunca falha a sessão
  parse_routing_table || :
  collect_gates     || :
  parse_profile     || :
  parse_roster      || :
  write_gate_policy || :
  cleanup_records   || :
  build_and_emit    || :
  return 0
}

main || warn "degradou (a sessão segue sem a injeção completa)"
exit 0
