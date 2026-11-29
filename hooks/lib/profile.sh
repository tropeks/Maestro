# shellcheck shell=bash
# hooks/lib/profile.sh — perfil da máquina: `vulcan` (Ponte, herdr, Spock) ou
# `standalone` (Maestro sozinho). Wish tropeks/Maestro#72.
#
# Fora da Vulcan o Maestro tem de funcionar calado: sem prova assinada do Spock
# no aceite e sem pedir diretor pela Ponte no gate de domínio. No perfil
# `vulcan`, nada muda.
#
# Precedência:
#   1. MAESTRO_PROFILE=vulcan|standalone (override explícito, teste/CI)
#   2. `profile: vulcan|standalone` em $MAESTRO_HOME/config.yaml (DATA_MODEL §10)
#   3. detecção: socket da Ponte (PONTE_MCP_SOCKET, default ~/.ponte/mcp.sock)
#      ou herdr (HERDR_BIN_PATH, default `herdr` no PATH) presentes = vulcan;
#      nenhum dos dois = standalone.
# Valor fora do vocabulário na env ou na config é ignorado (cai no passo seguinte).
#
# Bash puro, sem fork, sem rede. Sourced por hooks/lib/domain-gate.sh,
# lib/core-order-accept-proof.sh e pelo `maestro doctor`.

# maestro_profile_resolve — publica MAESTRO_PROFILE_VAL (vulcan|standalone) e
# MAESTRO_PROFILE_FROM (env|config|detectado: ponte|detectado: herdr|detectado: nada). rc 0 sempre.
# shellcheck disable=SC2034  # MAESTRO_PROFILE_* são publicadas para o chamador
maestro_profile_resolve() {
  local v="${MAESTRO_PROFILE:-}" cfg line bin
  MAESTRO_PROFILE_VAL=""; MAESTRO_PROFILE_FROM=""
  case "$v" in
    vulcan | standalone) MAESTRO_PROFILE_VAL="$v"; MAESTRO_PROFILE_FROM="env"; return 0 ;;
  esac
  cfg="${MAESTRO_HOME:-$HOME/.maestro}/config.yaml"
  if [[ -f "$cfg" && -r "$cfg" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" =~ ^profile:[[:space:]]*([a-z]+)[[:space:]]*(#.*)?$ ]]; then
        case "${BASH_REMATCH[1]}" in
          vulcan | standalone) MAESTRO_PROFILE_VAL="${BASH_REMATCH[1]}"; MAESTRO_PROFILE_FROM="config"; return 0 ;;
        esac
      fi
    done < "$cfg" 2>/dev/null || :
  fi
  if [[ -e "${PONTE_MCP_SOCKET:-$HOME/.ponte/mcp.sock}" ]]; then
    MAESTRO_PROFILE_VAL="vulcan"; MAESTRO_PROFILE_FROM="detectado: ponte"; return 0
  fi
  bin="${HERDR_BIN_PATH:-herdr}"
  if [[ -x "$bin" && ! -d "$bin" ]] || command -v "$bin" >/dev/null 2>&1; then
    MAESTRO_PROFILE_VAL="vulcan"; MAESTRO_PROFILE_FROM="detectado: herdr"; return 0
  fi
  MAESTRO_PROFILE_VAL="standalone"; MAESTRO_PROFILE_FROM="detectado: nada"
  return 0
}

# maestro_profile_standalone — rc 0 se o perfil vigente é standalone.
maestro_profile_standalone() {
  maestro_profile_resolve
  [[ "$MAESTRO_PROFILE_VAL" == "standalone" ]]
}
