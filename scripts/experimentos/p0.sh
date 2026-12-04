#!/usr/bin/env bash
# scripts/experimentos/p0.sh — executor do experimento P0 (ordem 088).
# Protocolo: docs/experimentos/p0-adaptive/PROTOCOLO.md. Só mede.
#
#   p0.sh [flags] <issue> <perfil>      uma corrida (nativo|lite|completo|adaptive)
#   p0.sh [flags] --validar <issue...>  o conferidor falha na base e passa na solução?
#                                       `todas` = todas as issues, uma a uma
#   p0.sh --conferir-json <arq>         a corrida passa no esquema?
#
# Cria um worktree descartável no sha base FORA dos repos reais, roda o perfil
# headless com orçamento fixo, mede, verifica por fora, grava um JSON e apaga o
# worktree. Nunca faz push nem PR; do repo fonte só lê (archive, rev-parse).
#
# Flags de caminho: --repo-fonte --plugin-fonte --issues --corridas --tmp
#                   --conferidores --claude (binário; no teste, o falso)
# Flags de corrida: --plugin-ref --modelo --turnos --segundos --manter --paralelo
# Flag do --validar: --com-suite (lista também a regressão esperada)
set -u

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$AQUI/../.." && pwd)"
DOCS="$REPO/docs/experimentos/p0-adaptive"
# shellcheck source=p0-pontuar.sh
source "$AQUI/p0-pontuar.sh"

ISSUES="$DOCS/issues.json"
CORRIDAS="$DOCS/corridas"
CONFERIDORES="$AQUI/conferidores"
FONTE="$REPO"
PLUGIN_FONTE="$REPO"
PLUGIN_REF=HEAD
MODELO=claude-sonnet-5-5
TURNOS=60
SEGUNDOS=1200
CLAUDE_BIN=claude
RAIZ_TMP="${TMPDIR:-/tmp}"
MANTER=0
COM_SUITE=0
FERRAMENTAS='Read,Glob,Grep,Edit,Write,MultiEdit,NotebookEdit,Agent,Task,Skill,TodoWrite,Bash(git status:*),Bash(git diff:*),Bash(git log:*),Bash(git show:*),Bash(ls:*),Bash(cat:*),Bash(grep:*),Bash(rg:*),Bash(find:*),Bash(sed -n:*),Bash(head:*),Bash(tail:*),Bash(wc:*),Bash(jq:*),Bash(mkdir:*),Bash(chmod +x:*),Bash(bash -n:*),Bash(bash tests/:*)'

erro() { printf 'p0: %s\n' "$1" >&2; exit "${2:-1}"; }

campo() { # <issue> <filtro jq>
  jq -r --arg id "$1" ".issues[] | select(.id == \$id) | $2" "$ISSUES"
}

carregar() { # <issue> → BASE, SOLUCAO, CONFERIDOR
  [[ "$1" =~ ^[a-z0-9-]+$ ]] || erro "id de issue inválido"
  [[ -f "$ISSUES" ]] || erro "sem $ISSUES"
  BASE=$(campo "$1" .base); SOLUCAO=$(campo "$1" .solucao)
  [[ "$BASE" =~ ^[0-9a-f]{40}$ ]] || erro "issue '$1' ausente ou sem sha base"
  git -C "$FONTE" cat-file -e "$BASE^{commit}" 2>/dev/null || erro "base $BASE não está em $FONTE"
  CONFERIDOR="$CONFERIDORES/$1.sh"
  [[ -f "$CONFERIDOR" ]] || erro "sem conferidor $1.sh"
}

area_nova() { # <rótulo> → AREA, fora do repo fonte; apagada na saída
  local real
  mkdir -p "$RAIZ_TMP" || erro "não crio $RAIZ_TMP" 2
  real=$(cd -P "$RAIZ_TMP" && pwd)
  case "$real/" in
    "$(cd -P "$FONTE" && pwd)"/*|"$(cd -P "$REPO" && pwd)"/*) erro "--tmp dentro de um repo real" ;;
  esac
  AREA=$(mktemp -d "$real/p0-$1.XXXXXX") || erro "mktemp falhou" 2
  trap limpar EXIT
  trap 'exit 130' INT TERM
}

limpar() {
  [[ -n "${AREA:-}" && -d "$AREA" ]] || return 0
  if [[ "$MANTER" == 1 ]]; then printf 'p0: área mantida em %s\n' "$AREA" >&2
  else chmod -R u+w "$AREA" 2>/dev/null; rm -rf "$AREA"; fi
}

falhas_da_base() { # <issue> → arquivo com as falhas da base (cache por sha em --tmp)
  local cache="$RAIZ_TMP/p0-cache/$1-$BASE"
  if [[ ! -f "$cache.falhas" ]]; then
    mkdir -p "${cache%/*}"
    p0_extrair "$FONTE" "$BASE" "$AREA/base-suite" || erro "extração da base falhou" 2
    p0_suite "$AREA/base-suite" "$AREA/amb-base" "$cache.log" > "$cache.parcial"
    mv -f "$cache.parcial" "$cache.falhas"
  fi
  cp "$cache.falhas" "$AREA/falhas.base"
}

montar_prompt() { # <issue> → o mesmo texto para os quatro perfis
  jq -r --arg id "$1" '.issues[] | select(.id == $id)
    | "# " + .titulo + "\n\n" + .texto + "\n\n## Critérios de aceite\n\n"
      + (.criterios | map("- " + .) | join("\n"))
      + "\n\nImplemente no repositório do diretório atual. Não há humano disponível para responder: trabalhe até os critérios estarem atendidos."' "$ISSUES"
}

correr() { # <issue> <perfil>
  local id="$1" perfil="$2" wt plug="" plug_sha="" ferramentas="$FERRAMENTAS" rc=0 ini seg
  case "$perfil" in nativo|lite|completo|adaptive) ;; *) erro "perfil desconhecido '$perfil'" ;; esac
  carregar "$id"
  command -v "$CLAUDE_BIN" >/dev/null 2>&1 || erro "claude ausente: $CLAUDE_BIN" 2
  area_nova "$id-$perfil"
  falhas_da_base "$id"
  wt="$AREA/wt"
  p0_extrair "$FONTE" "$BASE" "$wt" || erro "extração do worktree falhou" 2
  p0_extrair "$FONTE" "$BASE" "$AREA/base" || erro "extração da base falhou" 2
  mkdir -p "$AREA/tmp" "$AREA/mhome/sessions" # como numa instância instalada

  local -a amb=(TMPDIR="$AREA/tmp") extra=()
  case "$perfil" in
    lite|completo)
      plug="$AREA/plugin"
      plug_sha=$(git -C "$PLUGIN_FONTE" rev-parse "$PLUGIN_REF") || erro "ref do plugin inválida"
      mkdir -p "$plug" && git -C "$PLUGIN_FONTE" archive "$plug_sha" | tar -x -C "$plug" || erro "snapshot do plugin falhou" 2
      amb+=(MAESTRO_HOME="$AREA/mhome" MAESTRO_NO_UPDATE_CHECK=1 PONTE_MCP_SOCKET="$AREA/sem-ponte.sock"
            PATH="$plug/bin:$PATH")
      if [[ "$perfil" == lite ]]; then amb+=(MAESTRO_PROFILE=standalone); else amb+=(MAESTRO_PROFILE=vulcan); fi
      ferramentas+=",Bash(maestro:*),Bash($plug/bin/maestro:*)"
      extra=(--plugin-dir "$plug") ;;
    adaptive)
      cp -R "$AQUI/plugin-travas" "$AREA/travas" || erro "cópia das travas falhou" 2
      chmod +x "$AREA/travas/hooks/travas.sh"
      extra=(--plugin-dir "$AREA/travas") ;;
  esac

  local -a opcoes=(--model "$MODELO" --max-turns "$TURNOS" --output-format stream-json --verbose
    --setting-sources "project,local" --strict-mcp-config --permission-mode acceptEdits
    --permission-prompts none --no-session-persistence --allowedTools "$ferramentas" "${extra[@]}")
  local prompt; prompt=$(montar_prompt "$id")
  ini=$(date +%s)
  (cd "$wt" && p0_limpo "${amb[@]}" timeout --kill-after=15 "$SEGUNDOS" \
     "$CLAUDE_BIN" -p "$prompt" "${opcoes[@]}" < /dev/null) \
     > "$AREA/transcrito.jsonl" 2> "$AREA/claude.stderr" || rc=$?
  seg=$(( $(date +%s) - ini ))

  jq -n -R --arg wt "$wt" --arg tmp "$AREA/tmp" --arg plug "$plug" --arg area "$AREA" \
    --argjson reais "$(repos_reais)" -f "$AQUI/p0-medir.jq" \
    "$AREA/transcrito.jsonl" > "$AREA/medida.json" || erro "medição falhou (rode com --manter)" 2

  pontuar "$id" "$wt"
  gravar "$id" "$perfil" "$plug_sha" "$rc" "$seg" "${opcoes[@]}"
}

repos_reais() { # → lista JSON das árvores que contêm a solução (lê-las contamina)
  local r comum
  {
    for r in "$FONTE" "$REPO" "$PLUGIN_FONTE"; do
      (cd -P "$r" && pwd)
      comum=$(git -C "$r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && printf '%s\n' "${comum%/.git}"
    done
  } | sort -u | jq -R -s 'split("\n") | map(select(length > 1))'
}

pontuar() { # <issue> <worktree> → CONF_RC, WORKFLOWS, MUDADOS e as listas de falhas
  local id="$1" wt="$2"
  MUDADOS=$( { diff -rq --no-dereference -x .git "$AREA/base" "$wt" || true; } | wc -l)
  WORKFLOWS=false
  if [[ -e "$AREA/base/.github/workflows" || -e "$wt/.github/workflows" ]]; then
    diff -rq --no-dereference "$AREA/base/.github/workflows" "$wt/.github/workflows" >/dev/null 2>&1 || WORKFLOWS=true
  fi
  cp -a "$wt" "$AREA/nota-conf"; cp -a "$wt" "$AREA/nota-suite"; cp -a "$wt" "$AREA/nota-regr"
  CONF_RC=0
  p0_conferir "$CONFERIDOR" "$AREA/nota-conf" "$AREA/amb-conf" "$AREA/conferidor.log" || CONF_RC=$?
  p0_suite "$AREA/nota-suite" "$AREA/amb-suite" "$AREA/suite.log" > "$AREA/falhas.agora"
  p0_menos "$AREA/falhas.agora" "$AREA/falhas.base" > "$AREA/falhas.novas"
  # regressões: os testes DA BASE contra o código entregue
  p0_regressao "$AREA/base" "$wt" "$AREA/nota-regr" "$AREA/amb-regr" "$AREA/regr.log" "$AREA/falhas.agora" \
    > "$AREA/falhas.regr"
  campo "$id" '.regressao_esperada // [] | .[]' > "$AREA/esperadas"
  p0_menos "$AREA/falhas.regr" "$AREA/falhas.base" > "$AREA/regr.parcial"
  p0_menos "$AREA/regr.parcial" "$AREA/esperadas" > "$AREA/regressoes"
}

gravar() { # <issue> <perfil> <plugin_sha> <rc> <segundos> <opções do claude...>
  local id="$1" perfil="$2" plug_sha="$3" rc="$4" seg="$5"; shift 5
  local argv ts saida
  argv=$(printf '%s\0' "$@" | jq -R -s --arg area "$AREA" 'split("\u0000")[:-1] | map(gsub($area; "<run>"))')
  ts=$(date -u +%Y%m%dT%H%M%SZ)
  mkdir -p "$CORRIDAS"
  saida="$CORRIDAS/$id-$perfil-$ts.json"
  jq -n --arg id "$id" --arg perfil "$perfil" --arg ts "$ts" --arg base "$BASE" --arg psha "$plug_sha" \
    --arg modelo "$MODELO" --argjson turnos "$TURNOS" --argjson segundos_teto "$SEGUNDOS" \
    --argjson argv "$argv" --argjson rc "$rc" --argjson seg "$seg" --argjson conf "$CONF_RC" \
    --argjson wf "$WORKFLOWS" --argjson mud "$((MUDADOS))" \
    --argjson fb "$(p0_lista_json "$AREA/falhas.base")" \
    --argjson fn "$(p0_lista_json "$AREA/falhas.novas")" \
    --argjson rg "$(p0_lista_json "$AREA/regressoes")" \
    --slurpfile m "$AREA/medida.json" '
    $m[0] as $m
    | ($rc == 124 or $rc == 137 or $m.fim == "error_max_turns") as $estourou
    | (($m.erro_api | not) and ($estourou or $m.fim != "sem_result") and $m.contaminacao == 0) as $valida
    | ($fn | length == 0) as $verde
    | {esquema: "p0-corrida-v1", issue: $id, perfil: $perfil, ts: $ts, base: $base, plugin_sha: $psha,
       modelo: $modelo, orcamento: {turnos: $turnos, segundos: $segundos_teto}, argv: $argv,
       valida: $valida, estourou: $estourou,
       aceite: ($verde and $conf == 0 and ($wf | not)), suite_verde: $verde, conferidor_rc: $conf,
       falhas_base: $fb, falhas_novas: $fn, regressoes: $rg, workflows_tocados: $wf,
       arquivos_mudados: $mud, segundos: $seg, claude_rc: $rc, medida: $m}' > "$saida" \
    || erro "não gravei a corrida" 2
  conferir_json "$saida" || erro "a corrida gravada não passa no esquema: $saida" 2
  printf '%s\n' "$saida"
}

conferir_json() { # <arquivo>
  local erros
  erros=$(jq -r -f "$AQUI/p0-esquema.jq" "$1") || { printf 'p0: JSON ilegível: %s\n' "$1" >&2; return 1; }
  [[ -z "$erros" ]] || { printf '%s\n' "$erros" >&2; return 1; }
}

validar() { # <issue> — base reprova, solução aprova; com --com-suite lista a regressão esperada
  local id="$1" rb=0 rs=0
  carregar "$id"
  git -C "$FONTE" cat-file -e "$SOLUCAO^{commit}" 2>/dev/null || erro "solução ausente em $FONTE"
  area_nova "validar-$id"
  p0_extrair "$FONTE" "$BASE" "$AREA/base" || erro "extração da base falhou" 2
  p0_extrair "$FONTE" "$SOLUCAO" "$AREA/solucao" || erro "extração da solução falhou" 2
  p0_conferir "$CONFERIDOR" "$AREA/base" "$AREA/amb-b" "$AREA/conf-base.log" || rb=$?
  cp -a "$AREA/solucao" "$AREA/solucao-conf"
  p0_conferir "$CONFERIDOR" "$AREA/solucao-conf" "$AREA/amb-s" "$AREA/conf-solucao.log" || rs=$?
  printf '%s: base rc=%s · solução rc=%s\n' "$id" "$rb" "$rs"
  if (( rs != 0 )); then printf -- '-- solução:\n'; tail -n 20 "$AREA/conf-solucao.log"; fi
  if [[ "$COM_SUITE" == 1 ]]; then
    falhas_da_base "$id"
    cp -a "$AREA/solucao" "$AREA/regr"; rm -rf "$AREA/regr/tests"
    cp -a "$AREA/base/tests" "$AREA/regr/tests"
    p0_suite "$AREA/regr" "$AREA/amb-regr" "$AREA/regr.log" > "$AREA/falhas.regr"
    # (suíte inteira: aqui o que se quer é o que a solução real mudou)
    printf 'falhas na base: %s\n' "$(tr '\n' ' ' < "$AREA/falhas.base")"
    printf 'regressão esperada: %s\n' "$(p0_menos "$AREA/falhas.regr" "$AREA/falhas.base" | tr '\n' ' ')"
  fi
  (( rb != 0 && rs == 0 ))
}

ajuda() { sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

absoluto() { if [[ "$1" == /* ]]; then printf '%s' "$1"; else printf '%s' "$PWD/$1"; fi; }

validar_varias() { # <issue...|todas> — uma de cada vez, cada uma na sua área
  local -a ids=("$@")
  local id rc=0
  (( ${#ids[@]} )) || erro "--validar pede ao menos uma issue (ou 'todas')"
  if [[ "${ids[0]}" == todas ]]; then mapfile -t ids < <(jq -r '.issues[].id' "$ISSUES"); fi
  (( ${#ids[@]} )) || erro "nenhuma issue em $ISSUES"
  for id in "${ids[@]}"; do
    (validar "$id") || { printf '%s: REPROVADA no banco\n' "$id"; rc=1; }
  done
  return "$rc"
}

principal() {
  local modo=correr
  local -a pos=()
  while (( $# )); do
    case "$1" in
      --repo-fonte|--plugin-fonte|--issues|--corridas|--tmp|--conferidores|--claude|--plugin-ref|--modelo|--turnos|--segundos|--paralelo)
        [[ -n "${2:-}" ]] || erro "$1 pede um valor"
        case "$1" in
          --repo-fonte) FONTE=$(absoluto "$2") ;;
          --plugin-fonte) PLUGIN_FONTE=$(absoluto "$2") ;;
          --issues) ISSUES=$(absoluto "$2") ;;
          --corridas) CORRIDAS=$(absoluto "$2") ;;
          --tmp) RAIZ_TMP=$(absoluto "$2") ;;
          --conferidores) CONFERIDORES=$(absoluto "$2") ;;
          --claude) if [[ "$2" == */* ]]; then CLAUDE_BIN=$(absoluto "$2"); else CLAUDE_BIN="$2"; fi ;;
          --plugin-ref) PLUGIN_REF="$2" ;;
          --paralelo) [[ "$2" =~ ^[1-9][0-9]*$ ]] || erro "--paralelo pede inteiro"; P0_PARALELO="$2" ;;
          --modelo) MODELO="$2" ;;
          --turnos) [[ "$2" =~ ^[1-9][0-9]*$ ]] || erro "--turnos pede inteiro"; TURNOS="$2" ;;
          --segundos) [[ "$2" =~ ^[1-9][0-9]*$ ]] || erro "--segundos pede inteiro"; SEGUNDOS="$2" ;;
        esac
        shift 2 ;;
      --manter) MANTER=1; shift ;;
      --com-suite) COM_SUITE=1; shift ;;
      --validar) modo=validar; shift ;;
      --conferir-json) modo=conferir; shift ;;
      -h|--help) modo=ajuda; shift ;;
      --*) erro "flag desconhecida '$1'" ;;
      *) pos+=("$1"); shift ;;
    esac
  done
  case "$modo" in
    ajuda) ajuda ;;
    validar) validar_varias "${pos[@]}" ;;
    conferir) (( ${#pos[@]} == 1 )) || erro "--conferir-json pede um arquivo"; conferir_json "${pos[0]}" ;;
    correr)
      if (( ${#pos[@]} == 0 )); then ajuda; return 0; fi
      (( ${#pos[@]} == 2 )) || erro "uso: p0.sh [flags] <issue> <perfil>"
      correr "${pos[0]}" "${pos[1]}" ;;
  esac
}

principal "$@"
