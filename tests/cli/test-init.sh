#!/usr/bin/env bash
# wish tropeks/Maestro#75 — `maestro init` e primeiros passos em pt-BR e inglês.
# Cobre: diretório vazio (pergunta só tipo e nome; o INTENT passa no
# `intent --check`), diretório que já tem `.maestro/` (nada sobrescrito,
# byte a byte), fora de projeto ($HOME), tipo inválido e os dois guias.
# Hermético: HOME e MAESTRO_HOME em mktemp -d.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$REPO/bin/maestro"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/casa" MAESTRO_HOME="$tmp/casa/.maestro" MAESTRO_NO_UPDATE_CHECK=1
unset CLAUDE_PROJECT_DIR
mkdir -p "$HOME"

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }

# --- 1. diretório vazio, respostas pelo stdin --------------------------------
P1="$tmp/vazio"; mkdir -p "$P1"
out=$(cd "$P1" && printf 'servico\nRelatorio mensal\n' | "$BIN" init 2>"$tmp/err1"); rc=$?
chk "init em diretório vazio sai 0" "$rc" 0
[[ -f "$MAESTRO_HOME/config.yaml" ]] && ok "cria ~/.maestro/config.yaml" || bad "cria ~/.maestro/config.yaml"
[[ -d "$MAESTRO_HOME/logs" && -d "$MAESTRO_HOME/sessions" ]] \
  && ok "cria ~/.maestro/logs e sessions" || bad "cria ~/.maestro/logs e sessions"
[[ -f "$P1/.maestro/INTENT.md" ]] && ok "cria .maestro/INTENT.md" || bad "cria .maestro/INTENT.md"
(cd "$P1" && "$BIN" intent --check >/dev/null 2>&1); chk "maestro intent --check aceita o modelo" "$?" 0
chk "pergunta só duas coisas" "$(grep -o '\]: ' "$tmp/err1" | wc -l | tr -d ' ')" 2
grep -q 'tipo do projeto (codigo|servico)' "$tmp/err1" && ok "1ª pergunta: tipo" || bad "1ª pergunta: tipo"
grep -q 'nome do projeto' "$tmp/err1" && ok "2ª pergunta: nome" || bad "2ª pergunta: nome"
grep -q '^# Direção — Relatorio mensal$' "$P1/.maestro/INTENT.md" && ok "nome no INTENT" || bad "nome no INTENT"
grep -q 'tipo: servico' "$P1/.maestro/INTENT.md" && ok "tipo no INTENT" || bad "tipo no INTENT"
grep -q 'direção OK' <<<"$out" && ok "init mostra o check" || bad "init mostra o check"

# --- 2. padrões: Enter nas duas perguntas -------------------------------------
P2="$tmp/padrao"; mkdir -p "$P2"
(cd "$P2" && printf '\n\n' | "$BIN" init >/dev/null 2>&1); chk "init com padrões sai 0" "$?" 0
grep -q 'tipo: codigo' "$P2/.maestro/INTENT.md" && ok "tipo padrão = codigo" || bad "tipo padrão = codigo"
grep -q '^# Direção — padrao$' "$P2/.maestro/INTENT.md" && ok "nome padrão = diretório" || bad "nome padrão = diretório"
(cd "$P2" && "$BIN" intent --check >/dev/null 2>&1); chk "check aceita o modelo de codigo" "$?" 0

# --- 3. já tem .maestro/: nada sobrescrito ------------------------------------
P3="$tmp/existente"; mkdir -p "$P3/.maestro"
printf 'meu intent\n' > "$P3/.maestro/INTENT.md"
printf 'outra coisa\n' > "$P3/.maestro/run.conf"
printf 'update_channel: main\n' > "$MAESTRO_HOME/config.yaml"
antes=$( (cd "$P3/.maestro" && sha256sum INTENT.md run.conf; sha256sum "$MAESTRO_HOME/config.yaml") )
out=$(cd "$P3" && "$BIN" init </dev/null 2>"$tmp/err3"); rc=$?
depois=$( (cd "$P3/.maestro" && sha256sum INTENT.md run.conf; sha256sum "$MAESTRO_HOME/config.yaml") )
chk "init com .maestro/ existente sai 0" "$rc" 0
chk "nada sobrescrito (INTENT, run.conf, config.yaml)" "$depois" "$antes"
grep -q 'mantido' <<<"$out" && ok "diz que manteve" || bad "diz que manteve"
[[ ! -s "$tmp/err3" ]] && ok "sem pergunta quando o INTENT já existe" || bad "sem pergunta quando o INTENT já existe"
chk "nenhum arquivo novo em .maestro/" "$(ls -A "$P3/.maestro" | tr '\n' ' ')" "INTENT.md run.conf "

# --- 4. fora de projeto: só a máquina -----------------------------------------
rm -rf "$MAESTRO_HOME"
(cd "$HOME" && "$BIN" init </dev/null >/dev/null 2>&1); chk "init em \$HOME sai 0" "$?" 0
[[ -f "$MAESTRO_HOME/config.yaml" && ! -e "$MAESTRO_HOME/INTENT.md" ]] \
  && ok "em \$HOME só a configuração da máquina" || bad "em \$HOME só a configuração da máquina"

# --- 5. flags e tipo inválido -------------------------------------------------
P5="$tmp/flags"; mkdir -p "$P5"
"$BIN" init --project "$P5" --tipo codigo --nome x </dev/null >/dev/null 2>"$tmp/err5"
chk "--tipo/--nome não perguntam" "$(wc -c < "$tmp/err5" | tr -d ' ')" 0
P6="$tmp/invalido"; mkdir -p "$P6"
"$BIN" init --project "$P6" --tipo planilha --nome x >/dev/null 2>&1; chk "tipo inválido sai 1" "$?" 1
[[ ! -e "$P6/.maestro" ]] && ok "tipo inválido não grava nada" || bad "tipo inválido não grava nada"

# --- 6. primeiros passos nos dois idiomas -------------------------------------
for d in PRIMEIROS-PASSOS GETTING-STARTED; do
  f="$REPO/docs/$d.md"
  if [[ -f "$f" ]]; then ok "$d.md existe"; else bad "$d.md existe"; continue; fi
  for k in 'maestro init' 'maestro run' 'maestro retro' 'MAESTRO_OFF=1' '/plugin install'; do
    grep -qF "$k" "$f" && ok "$d cita $k" || bad "$d cita $k"
  done
  # duas páginas = até 120 linhas
  n=$(wc -l < "$f"); (( n <= 120 )) && ok "$d em até duas páginas ($n linhas)" || bad "$d em até duas páginas ($n linhas)"
done
head -15 "$REPO/README.md" | grep -q 'docs/GETTING-STARTED.md' && ok "README aponta GETTING-STARTED no começo" \
  || bad "README aponta GETTING-STARTED no começo"
head -15 "$REPO/README.pt-BR.md" | grep -q 'docs/PRIMEIROS-PASSOS.md' && ok "README.pt-BR aponta PRIMEIROS-PASSOS no começo" \
  || bad "README.pt-BR aponta PRIMEIROS-PASSOS no começo"

if [[ $fail -eq 0 ]]; then echo "SUITE OK (test-init.sh)"; else echo "FALHAS em test-init.sh" >&2; fi
exit $fail
