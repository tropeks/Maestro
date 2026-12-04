#!/usr/bin/env bash
# wish Maestro#73 — sem padrões da instância do Capitão.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
P=$(projeto p)
export HOME="$SB/casa"; mkdir -p "$HOME"
unset MAESTRO_TELEMETRY_REMOTE
saida=$(no_projeto "$P" "$M" telemetry 2>&1)
confere "telemetry sem remoto explica como configurar" contem "$saida" '\-\-remote'
confere "telemetry sem remoto não cita repo do Capitão" sem "$saida" 'tropeks|rcosta00|github\.com'
confere "nenhum clone de telemetria nasce" test ! -e "$MAESTRO_HOME/telemetry"
padrao=$(grep -v '^[[:space:]]*#' "$ARV/bin/maestro-graph-refresh")
confere "graph-refresh sem ~/dev como padrão" sem "$padrao" '\$HOME/dev|~/dev'
confere "plugin.json sem caminho nem usuário do Capitão" sem "$(cat "$ARV/.claude-plugin/plugin.json")" 'rcosta00|~/dev|/home/'
for f in README.md README.pt-BR.md; do
  confere "$f ensina a instalar de um clone" arq_contem "$ARV/$f" 'git clone'
  confere "$f sem --plugin-dir preso a ~/dev" sem "$(cat "$ARV/$f")" 'plugin[^[:space:]]* +~/dev'
done
fim
