#!/usr/bin/env bash
# Wish tropeks/Maestro#73 (INTENT v7, instalação limpa): sem `--remote`, a
# telemetria entre máquinas não tem repo padrão. `maestro telemetry` explica
# como configurar e nenhuma operação de git com rede é tentada.
#
# Hermético: MAESTRO_HOME e HOME no mktemp, sem config.yaml; um `git` falso na
# frente do PATH anota cada chamada (e repassa ao git real), para provar que
# nada de clone/fetch/pull/push/ls-remote acontece e que nenhuma URL aparece.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$REPO/bin/maestro"
SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }
has() { if grep -qF -- "$2" "$3"; then ok "$1"; else bad "$1 (não achou: $2)"; fi; }
hasnt() { if grep -qE -- "$2" "$3"; then bad "$1 (achou: $2)"; else ok "$1"; fi; }

REALGIT=$(command -v git) || { echo "FAIL git ausente (dependência declarada)"; exit 1; }
FAKEBIN="$SANDBOX/bin"; CALLS="$SANDBOX/git-calls"
mkdir -p "$FAKEBIN"; : > "$CALLS"
cat > "$FAKEBIN/git" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$CALLS"
exec "$REALGIT" "\$@"
SH
chmod +x "$FAKEBIN/git"

H="$SANDBOX/home"; mkdir -p "$H/.maestro/logs"
OUTF="$SANDBOX/out"; ERRF="$SANDBOX/err"
T() { # T <args de maestro telemetry>
  env -u MAESTRO_TELEMETRY_REMOTE HOME="$H" MAESTRO_HOME="$H/.maestro" PATH="$FAKEBIN:$PATH" \
    "$BIN" telemetry "$@" >"$OUTF" 2>"$ERRF"
  RC=$?
}
NET='(^| )(clone|fetch|pull|push|ls-remote|remote add)( |$)'
URL='(github\.com|tropeks|rcosta00|https?://|git@)'

echo "-- maestro telemetry sem --remote: ajuda de configuração"
T
chk "exit 0" "$RC" "0"
has "diz que está desligada" "telemetria: desligada (sem telemetry_remote" "$OUTF"
has "diz que não há repo padrão" "não há repo padrão" "$OUTF"
has "diz como ligar com o repo do usuário" "maestro telemetry --remote <url-do-seu-repo>" "$OUTF"
has "diz como desligar" "maestro telemetry --off" "$OUTF"
hasnt "nenhuma URL nem repo de ninguém na saída" "$URL" "$OUTF"

echo "-- --push e --pull sem remoto: mesma ajuda, exit 1, sem rede"
for f in --push --pull; do
  T "$f"
  chk "$f exit 1" "$RC" "1"
  has "$f mostra a ajuda" "não há repo padrão" "$OUTF"
  hasnt "$f sem URL na saída" "$URL" "$OUTF"
done

echo "-- nenhum repo padrão foi tentado"
hasnt "git nunca chamado com operação de rede" "$NET" "$CALLS"
hasnt "git nunca recebeu URL" "$URL" "$CALLS"
if [[ -e "$H/.maestro/telemetry" ]]; then bad "clone local não pode nascer sem remoto"; else ok "clone local não nasceu"; fi
if [[ -e "$H/.maestro/config.yaml" ]] && grep -q '^telemetry_remote:' "$H/.maestro/config.yaml"; then
  bad "config.yaml ganhou telemetry_remote sem --remote"
else
  ok "config.yaml sem telemetry_remote"
fi

exit "$fail"
