#!/usr/bin/env bash
# wish Maestro#79 — fluxo explorar. Conferência de tabela e de comando.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
T="$ARV/config/routing-table.yaml"
bloco=$(awk '/^  explorar:/ { on = 1; print; next } on && /^  [a-z]/ { on = 0 } on && /^[a-z]/ { on = 0 } on' "$T" | grep -v '^ *#')
confere "a tabela tem o fluxo explorar" test -n "$bloco"
confere "exploration: parallel" contem "$bloco" 'exploration: *parallel'
confere "N padrão 3" contem "$bloco" '(^|[{ ,])n: *3'
confere "explorar fora das rotas automáticas" sem "$(grep -v '^ *#' "$T" | grep 'intent:')" 'explorar'
C="$ARV/commands/explorar.md"
confere "existe o comando /explorar" test -f "$C"
for termo in 'risco' 'custo' 'complexidade' 'reversibilidade' 'evid' 'recomend' 'subagent'; do
  confere "o comando cobre: $termo" arq_contem "$C" "$termo"
done
fim
