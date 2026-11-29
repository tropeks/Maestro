#!/usr/bin/env bash
# wish_74 — tests/e2e/instalacao-limpa.sh, hermético: um `docker` falso roda o --dentro nesta máquina
# (sem apt, sem rede: clona o próprio repo por caminho local) e um `claude` falso registra as chamadas.
# Prova: os passos rodam até o aceite, o tempo sai em segundos, o teto reprova, nada do $HOME do host
# entra no container, e sem credencial o passo do Claude é pulado com aviso.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
E2E="$REPO/tests/e2e/instalacao-limpa.sh"

source "$REPO/tests/lib/env-clean.sh"
maestro_env_clean_inherit

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

FB="$tmp/fakebin"; ROOT="$tmp/container"; mkdir -p "$FB" "$ROOT/home"
cat > "$FB/docker" <<'DOCKER'
#!/usr/bin/env bash
# docker falso: create guarda os argumentos, cp copia para $FAKE_ROOT, start -a roda o --dentro
case "$1" in
  create) shift; rm -rf "$FAKE_ROOT/opt" "$FAKE_ROOT/bin" "$FAKE_ROOT/home" "$FAKE_ROOT/claude.calls"
          mkdir -p "$FAKE_ROOT/home"; printf '%s\n' "$@" > "$FAKE_ROOT/create.args"; echo cid-falso ;;
  cp)     cp "$2" "$FAKE_ROOT/${3#*:}" ;;
  start)  env -u ANTHROPIC_API_KEY -u CLAUDE_CODE_OAUTH_TOKEN HOME="$FAKE_ROOT/home" \
            MAESTRO_E2E_DEPS=pula MAESTRO_E2E_CLONE="$FAKE_ROOT/opt/maestro" \
            MAESTRO_E2E_BIN_DIR="$FAKE_ROOT/bin" bash "$FAKE_ROOT/instalacao-limpa.sh" --dentro ;;
  rm)     : ;;
esac
DOCKER
cat > "$FB/claude" <<'CLAUDE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_ROOT/claude.calls"
CLAUDE
command -v bun >/dev/null || printf '#!/bin/sh\nexit 0\n' > "$FB/bun"
chmod +x "$FB"/*

export FAKE_ROOT="$ROOT" MAESTRO_E2E_REPO="$REPO" MAESTRO_E2E_REF=HEAD
roda() { env -u ANTHROPIC_API_KEY -u CLAUDE_CODE_OAUTH_TOKEN PATH="$FB:$PATH" "$@" bash "$E2E" 2>&1; }

echo "-- (1) instalação completa, sem credencial do Claude"
out=$(roda); rc=$?
[[ $rc -eq 0 ]] && ok "(1) exit 0" || bad "(1) exit $rc: $(tail -5 <<<"$out")"
grep -qE '^tempo_total_s=[0-9]+$' <<<"$out" && ok "(1) imprime o tempo total em segundos" || bad "(1) sem tempo_total_s"
grep -q '^doctor: ok' <<<"$out" && ok "(1) maestro doctor rodou e passou" || bad "(1) doctor não passou"
grep -q 'ordem 001 ACEITA' <<<"$out" && ok "(1) a ordem de exemplo chegou ao aceite" || bad "(1) sem aceite"
grep -q '^AVISO: sem credencial do Claude' <<<"$out" && ok "(1) passo do Claude pulado com aviso" || bad "(1) sem o aviso"
grep -q '^ok: instalação limpa de ponta a ponta' <<<"$out" && ok "(1) o resto rodou depois do aviso" || bad "(1) parou no aviso"
grep -qx "plugin marketplace add $ROOT/opt/maestro" "$ROOT/claude.calls" \
  && grep -qx 'plugin install maestro@maestro' "$ROOT/claude.calls" \
  && ok "(1) plugin instalado pelo claude (marketplace + install)" || bad "(1) plugin não instalado"
[[ -L "$ROOT/bin/maestro" ]] && ok "(1) CLI ligado no PATH" || bad "(1) sem o link do CLI"

echo "-- (2) nada do \$HOME do host vai para o container"
A="$ROOT/create.args"
grep -qxE -- '-v|--volume|--mount|--volumes-from' "$A" && bad "(2) create monta volume" || ok "(2) create sem volume"
grep -qF -- "$HOME" "$A" && bad "(2) create cita o \$HOME do host" || ok "(2) create não cita o \$HOME do host"
grep -qx 'debian:bookworm-slim' "$A" && ok "(2) imagem Debian limpa" || bad "(2) imagem: $(tr '\n' ' ' < "$A")"
corpo_fora=$(sed -n '/^fora() {/,/^}/p' "$E2E")
grep -q 'HOME' <<<"$corpo_fora" && bad "(2) o lado de fora lê HOME" || ok "(2) o lado de fora não lê HOME"
grep -qE 'https?://' <<<"$(sed -n '/^dentro() {/,/^}/p' "$E2E" | grep -v 'MAESTRO_E2E_REPO:-')" \
  && bad "(2) o --dentro baixa algo além do clone" || ok "(2) rede no --dentro só no clone (o resto é instala_deps)"

echo "-- (3) teto estourado reprova"
out=$(roda MAESTRO_E2E_TETO_S=-1); rc=$?
[[ $rc -eq 1 ]] && ok "(3) exit 1 acima do teto" || bad "(3) exit $rc"
grep -q 'passou do teto' <<<"$out" && ok "(3) diz que passou do teto" || bad "(3) sem a mensagem"
grep -q 'MAESTRO_E2E_TETO_S:-1800' "$E2E" && ok "(3) teto padrão 1800 s" || bad "(3) teto padrão não é 1800"

echo "-- (4) sem docker: ambiente, não falha"
out=$(env PATH="$tmp/vazio" /bin/bash "$E2E" 2>&1); rc=$?
[[ $rc -eq 2 ]] && ok "(4) exit 2 sem docker" || bad "(4) exit $rc: $out"

exit $fail
