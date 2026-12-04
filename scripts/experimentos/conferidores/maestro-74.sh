#!/usr/bin/env bash
# wish Maestro#74 — e2e de instalação limpa. Conferência ESTÁTICA: o container
# não roda dentro do banco.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
S="$ARV/tests/e2e/instalacao-limpa.sh"
confere "o script existe" test -f "$S"
confere "sintaxe bash válida" bash -n "$S"
for termo in 'debian' 'bun' 'jq' 'flock' 'clone' 'doctor' '1800' 'exit 1' 'credenc|ANTHROPIC|OAUTH'; do
  confere "o script trata: $termo" arq_contem "$S" "$termo"
done
confere "README diz como rodar" grep -q 'instalacao-limpa.sh' "$ARV/README.md" "$ARV/README.pt-BR.md"
fim
