#!/usr/bin/env bash
# wish Maestro#78 — custo por tarefa aceita no retro. Só o caso sem dado é
# conferível de fora: o formato do log de custo não está na wish.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
export HOME="$SB/casa"; mkdir -p "$HOME" "$MAESTRO_HOME/logs"
P=$(projeto p)
saida=$(no_projeto "$P" "$M" retro 2>&1)
linha=$(grep -iA2 'custo por tarefa aceita' <<<"$saida")
confere "retro tem a linha de custo por tarefa aceita" test -n "$linha"
confere "sem dado na janela diz 'sem dado'" contem "$linha" 'sem dado'
confere "sem float na linha" sem "$linha" '[0-9]+[.,][0-9]+ *tok'
fim
