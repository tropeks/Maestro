#!/usr/bin/env bash
# wish Maestro#75 — maestro init e primeiros passos.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
export HOME="$SB/casa"; mkdir -p "$HOME"
P=$(projeto p)
rc=0; printf 'servico\nAcme\n' | no_projeto "$P" "$M" init >/dev/null 2>&1 || rc=$?
confere "init respondendo duas perguntas sai 0" test "$rc" -eq 0
confere "configuração mínima da máquina" test -f "$MAESTRO_HOME/config.yaml"
confere "INTENT de modelo criado" test -f "$P/.maestro/INTENT.md"
confere "intent --check aceita o modelo" no_projeto "$P" "$M" intent --check
printf 'marca do dono\n' >> "$P/.maestro/INTENT.md"
cp "$P/.maestro/INTENT.md" "$SB/antes"
printf 'codigo\nOutro\n' | no_projeto "$P" "$M" init >/dev/null 2>&1
confere "segundo init não sobrescreve" cmp -s "$SB/antes" "$P/.maestro/INTENT.md"
for f in docs/PRIMEIROS-PASSOS.md docs/GETTING-STARTED.md; do
  for termo in 'maestro init' 'MAESTRO_OFF=1' 'retro'; do
    confere "$f cobre: $termo" arq_contem "$ARV/$f" "$termo"
  done
done
for f in README.md README.pt-BR.md; do
  confere "$f aponta os primeiros passos no começo" contem "$(head -n 40 "$ARV/$f")" 'PRIMEIROS-PASSOS|GETTING-STARTED'
done
fim
