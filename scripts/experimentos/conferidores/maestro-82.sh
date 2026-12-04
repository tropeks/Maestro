#!/usr/bin/env bash
# wish Maestro#82 — instrução por tarefa com teto de tokens.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
export HOME="$SB/casa"; mkdir -p "$HOME"
unset MAESTRO_CLAUDE_BIN
P=$(projeto p); mkdir -p "$P/.maestro/instrucoes" "$P/.maestro/tarefas"
printf 'use frases curtas\n' > "$P/.maestro/instrucoes/proposta.md"
printf 'nao nomeada\n' > "$P/.maestro/instrucoes/outra.md"
printf '# Tarefa\n\ninstrucoes: [proposta.md]\n\nescreva a proposta\n' > "$P/.maestro/tarefas/t1.md"
claude_falso 0
rc=0; saida=$(no_projeto "$P" timeout 20 "$M" run --dry-run t1 2>&1) || rc=$?
confere "dry-run sai 0" test "$rc" -eq 0
confere "dry-run mostra a instrução nomeada" contem "$saida" 'proposta\.md'
confere "dry-run não carrega a não nomeada" sem "$saida" 'outra\.md'
confere "dry-run mostra tamanho" contem "$saida" '[0-9]+'
sleep 2
confere "dry-run não lança" test ! -e "$SB/argv"
head -c 60000 /dev/zero | tr '\0' 'a' > "$P/.maestro/instrucoes/proposta.md"
rc=0; saida=$(no_projeto "$P" timeout 20 "$M" run t1 2>&1) || rc=$?
confere "acima do teto recusa" test "$rc" -ne 0
confere "diz de qual arquivo" contem "$saida" 'proposta\.md'
confere "diz o teto" contem "$saida" '8000'
sleep 2
confere "recusa antes de lançar" test ! -e "$SB/argv"
fim
