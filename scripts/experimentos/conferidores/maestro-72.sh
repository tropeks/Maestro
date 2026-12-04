#!/usr/bin/env bash
# wish Maestro#72 — perfil vulcan opcional.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
P=$(projeto p)
export HOME="$SB/casa"; mkdir -p "$HOME"
unset MAESTRO_PROFILE
export PONTE_MCP_SOCKET="$HOME/.ponte/mcp.sock" HERDR_BIN_PATH=herdr

printf 'profile: standalone\n' > "$MAESTRO_HOME/config.yaml"
confere "doctor mostra o perfil da config" contem "$(no_projeto "$P" "$M" doctor 2>&1)" 'standalone'
rm -f "$MAESTRO_HOME/config.yaml"
confere "sem chave e sem peças: detecta standalone" contem "$(no_projeto "$P" "$M" doctor 2>&1)" 'standalone'
mkdir -p "$SB/herdr"; printf '#!/bin/sh\nexit 0\n' > "$SB/herdr/herdr"; chmod +x "$SB/herdr/herdr"
confere "com herdr no PATH: detecta vulcan" contem "$(PATH="$SB/herdr:$PATH" no_projeto "$P" "$M" doctor 2>&1)" 'perfil.*vulcan|profile.*vulcan'

for h in session-start user-prompt-submit stop-turno pre-director-ask; do
  rc=0
  printf '{"session_id":"s72","cwd":"%s","prompt":"oi","tool_name":"mcp__x__director_ask","tool_input":{}}' "$P" \
    | no_projeto "$P" bash "$ARV/hooks/$h.sh" >/dev/null 2>"$SB/err" || rc=$?
  confere "hook $h sai 0" test "$rc" -eq 0
  confere "hook $h calado no stderr" test ! -s "$SB/err"
done
fim
