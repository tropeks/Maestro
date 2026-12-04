#!/usr/bin/env bash
# wish Maestro#83 — /tarefa e aviso de fim no próximo prompt.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
export HOME="$SB/casa"; mkdir -p "$HOME"
unset MAESTRO_CLAUDE_BIN
C="$ARV/commands/tarefa.md"
confere "existe o comando /tarefa" test -f "$C"
confere "o comando usa maestro run" arq_contem "$C" 'maestro run|maestro" run|bin/maestro'
confere "o comando fala em critério de pronto" arq_contem "$C" 'pronto'
P=$(projeto p)
claude_falso 0
id=$(no_projeto "$P" timeout 20 "$M" run "tarefa curta" 2>/dev/null | tail -n1)
confere "o run termina" espera_estado "$P" "${id:-sem-id}" '(^| )ok( |$)'
prompt() { # → stdout do hook
  printf '{"session_id":"s83","cwd":"%s","prompt":"oi"}' "$P" \
    | no_projeto "$P" bash "$ARV/hooks/user-prompt-submit.sh" 2>/dev/null
}
rc=0; desligado=$(MAESTRO_OFF=1 prompt) || rc=$?
confere "MAESTRO_OFF=1 sem erro" test "$rc" -eq 0
confere "MAESTRO_OFF=1 sem aviso" sem "$desligado" "${id:-sem-id}"
aviso=$(prompt)
confere "o próximo prompt avisa o id" contem "$aviso" "${id:-sem-id}"
confere "o aviso traz o caminho do relatório" contem "$aviso" 'relatorio'
confere "o aviso é uma linha só" test "$(grep -c "${id:-sem-id}" <<<"$aviso")" -eq 1
confere "o hook não chama bun" sem "$(grep -v '^[[:space:]]*#' "$ARV/hooks/user-prompt-submit.sh")" '(^|[;&|(] *)bun '
fim
