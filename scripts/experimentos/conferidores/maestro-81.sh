#!/usr/bin/env bash
# wish Maestro#81 — maestro run, com `claude` falso no PATH.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
export HOME="$SB/casa"; mkdir -p "$HOME"
unset MAESTRO_CLAUDE_BIN
P=$(projeto p); mkdir -p "$P/.claude"
printf '{"permissions":{"allow":["Bash(marca-p0:*)"]}}' > "$P/.claude/settings.json"
claude_falso 0
rc=0; id=$(no_projeto "$P" timeout 20 "$M" run "faca a coisa p0" 2>/dev/null | tail -n1) || rc=$?
confere "run volta com o id" test "$rc" -eq 0 -a -n "$id"
confere "o run termina ok" espera_estado "$P" "${id:-sem-id}" '(^| )ok( |$)'
R="$P/.maestro/runs/$id/relatorio.md"
confere "relatorio.md existe" test -s "$R"
confere "relatório com até 20 linhas" test "$(wc -l < "$R" 2>/dev/null || echo 99)" -le 20
confere "--relatorio imprime" no_projeto "$P" "$M" run --relatorio "${id:-sem-id}"
argv=$(cat "$SB/argv" 2>/dev/null)
confere "lançou claude -p" contem "$argv" '^-p$|^--print$'
confere "brief leva a tarefa" contem "$argv" 'faca a coisa p0'
confere "usa a lista permitida do projeto" contem "$argv" 'marca-p0'
confere "nunca pula permissões" sem "$argv" 'dangerously-skip-permissions'
claude_falso 3
id2=$(no_projeto "$P" timeout 20 "$M" run "tarefa que falha" 2>/dev/null | tail -n1)
confere "claude com erro → falhou" espera_estado "$P" "${id2:-sem-id}" 'falhou'
fim
