# shellcheck shell=bash
# hooks/lib/domain-gate.sh — o `gate: domain` no Stop (E28, diretoria por domínio).
#
# O plano de feature/refactor segue sem humano; quando toca domínio, o
# `maestro decide` (src/cli.ts) grava no record o bloco `domain` com o pedido ao
# diretor do domínio (DATA_MODEL §3 v1.26). Aqui o Stop (gate-report.sh) lê
# esse bloco por regex — presença + enum, sem parser, como o resto do hook — e,
# com o pedido pendente e a Ponte presente, segura a rodada para o gerente
# chamar `director.ask`/`director.wait`. Sem Ponte, só o arquivo de gate e o
# report ao herdr (fluxo manual, I-2). Timeout nunca aprova: nada aqui olha
# relógio para liberar; o TTL é só a rede de não-laço do `_maestro_mcp_ask_gate`.
#
# Sourced por hooks/gate-report.sh (que define `_maestro_mcp_ask_gate`,
# `ponte_sock` e `reentry` antes de chamar `maestro_domain_ask`). Bash puro,
# sem fork, sem rede.
#
# Perfil `standalone` (hooks/lib/profile.sh, wish #72): sem Ponte não há diretor
# a quem perguntar, então o record com bloco `domain` é lido como o workflow que
# ele é (feature/refactor) e cai no gate local de plano (`approach: pendente`).
# No perfil `vulcan`, nada muda.
# shellcheck source=profile.sh
source "${BASH_SOURCE[0]%/*}/profile.sh" 2>/dev/null || true

# Texto fixo, ASCII, nunca cita o pedido (alvos e efeitos são do projeto). O
# pedido vai no campo `domain_requests` do director.ask (v1.27, API_SPEC §5.4.2
# da Enterprise); as linhas `pedido:` na pergunta ficam para a Ponte anterior à
# v1.27, que descarta o campo que não conhece. Run headless (director.wait_for):
# a decisão chega como texto da retomada, que não é resultado de tool — só o
# director.wait espelha (hooks/post-director-wait.sh).
MCP_DOMAIN_REASON_JSON='{"decision":"block","reason":"maestro: o plano desta sessao tocou dominio (gate domain) e o pedido ao diretor do dominio esta pendente. Chame a tool MCP director.ask uma vez com o campo domain_requests igual a lista da linha domain_requests: que o maestro decide imprimiu (titulo curto; na pergunta, as linhas pedido:), depois director.wait em laco (ate 5 min por chamada, teto de 30 min). Num run que espera por director.wait_for, ao retomar chame director.wait uma vez com o decision_id. So a resposta do director.wait e registrada, sozinha, pelo maestro, sem conduct. Sem resposta, a edicao dos alvos do plano segue suspensa: timeout nao aprova."}'

# maestro_domain_read <corpo do record> <settled 0|1>
#   rc 0 = record de workflow com `gate: domain` (tem o bloco `domain`); rc 1 = não.
#   Publica dom_status, dom_names ("security, infrastructure") e dom_gate
#   ("domain" quando o pedido não liberou e não há desfecho; senão vazio).
#   Record de gate domain NUNCA abre gate plan, mesmo com approach pendente
#   (no perfil standalone, rc 1: o record vira o gate local de plano).
# shellcheck disable=SC2034  # dom_* são publicadas para o gate-report.sh
maestro_domain_read() {
  local body="$1" settled="${2:-0}" d
  dom_status=""; dom_names=""; dom_gate=""
  [[ "$body" =~ \"domain\"[[:space:]]*:[[:space:]]*\{[[:space:]]*\"status\"[[:space:]]*:[[:space:]]*\"([a-z_]+)\" ]] || return 1
  if declare -F maestro_profile_standalone >/dev/null && maestro_profile_standalone; then return 1; fi
  dom_status="${BASH_REMATCH[1]}"
  for d in security infrastructure; do
    if [[ "$body" =~ \"domain\"[[:space:]]*:[[:space:]]*\"$d\" ]]; then dom_names+="$d, "; fi
  done
  dom_names="${dom_names%, }"
  case "$dom_status" in
    # approved_with_conditions também: não libera a edição (o Maestro não verifica condição).
    pending|needs_evidence|revise|denied|escalate|approved_with_conditions) if [[ "$settled" == 0 ]]; then dom_gate="domain"; fi ;;
  esac
  return 0
}

# maestro_domain_ask — só com pedido `pending` e socket da Ponte presente,
# uma vez por TTL (marcador `<sid>_domain`), sem depender da linha canônica:
# o pedido é FATO do record, não frase do gerente. Decisão que não libera
# (needs_evidence/revise/denied/escalate) não se pergunta de novo — muda o plano.
# shellcheck disable=SC2154  # ponte_sock e reentry vêm do gate-report.sh
maestro_domain_ask() {
  if [[ "$dom_status" == "pending" && -e "$ponte_sock" ]] && (( reentry == 0 )); then
    MCP_ASK_REASON_JSON="$MCP_DOMAIN_REASON_JSON" _maestro_mcp_ask_gate domain
  fi
  return 0
}
