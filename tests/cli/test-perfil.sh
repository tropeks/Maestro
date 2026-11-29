#!/usr/bin/env bash
# Wish tropeks/Maestro#72 — perfil `vulcan|standalone` (hooks/lib/profile.sh).
#
# Cobre os critérios: (1) chave `profile:` em $MAESTRO_HOME/config.yaml, detecção
# sem a chave e o `maestro doctor` mostrando o perfil; (2) HOME limpo, sem
# ~/.ponte e sem herdr: os hooks saem 0 e calados; (3) aceite sem prova do Spock
# no standalone e recusa igual à de hoje no vulcan; (4) gate domain → gate local
# de plano no standalone, sem pedir diretor pela Ponte.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$REPO/bin/maestro"
STOP="$REPO/hooks/gate-report.sh"
source "$REPO/tests/lib/env-clean.sh"
maestro_env_clean_inherit
unset MAESTRO_PROFILE PONTE_MCP_SOCKET HERDR_BIN_PATH HERDR_ENV HERDR_PANE_ID MAESTRO_ACCEPT_REQUIRE_PROOF

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }

SB=$(mktemp -d)
trap 'rm -rf "$SB"' EXIT
export MAESTRO_NO_UPDATE_CHECK=1

# PATH sem herdr: só os diretórios do sistema (herdr nunca mora lá nos runners).
SYS_PATH="/usr/local/bin:/usr/bin:/bin"
command -v bun >/dev/null 2>&1 && SYS_PATH="$(dirname "$(command -v bun)"):$SYS_PATH"
PATH="$SYS_PATH" command -v herdr >/dev/null 2>&1 && { echo "skip herdr instalado no sistema"; exit 0; }
FAKE_HERDR="$SB/bin/herdr"; mkdir -p "$SB/bin"
printf '#!/bin/bash\nexit 0\n' > "$FAKE_HERDR"; chmod +x "$FAKE_HERDR"

perfil() { # <HOME> [env extra...] → linha "perfil: ..." do doctor
  local h="$1"; shift
  env -i HOME="$h" PATH="$SYS_PATH" MAESTRO_NO_UPDATE_CHECK=1 "$@" "$BIN" doctor 2>/dev/null \
    | sed -n 's/^ok *perfil: //p' | head -1
}

echo "-- (1) chave profile: e detecção, mostradas no doctor"
H="$SB/h1"; mkdir -p "$H"
chk "sem chave, sem Ponte, sem herdr → standalone detectado" "$(perfil "$H")" "standalone (detectado: nada)"
mkdir -p "$H/.ponte"; : > "$H/.ponte/mcp.sock"
chk "socket da Ponte presente → vulcan detectado" "$(perfil "$H")" "vulcan (detectado: ponte)"
rm -rf "$H/.ponte"
chk "herdr presente → vulcan detectado" "$(perfil "$H" HERDR_BIN_PATH="$FAKE_HERDR")" "vulcan (detectado: herdr)"
mkdir -p "$H/.maestro"; printf 'update_check: false\nprofile: standalone\n' > "$H/.maestro/config.yaml"
chk "chave profile: standalone vence a detecção" "$(perfil "$H" HERDR_BIN_PATH="$FAKE_HERDR")" "standalone (config)"
printf 'profile: vulcan  # comentário\n' > "$H/.maestro/config.yaml"
chk "chave profile: vulcan vale sem Ponte nem herdr" "$(perfil "$H")" "vulcan (config)"
printf 'profile: outro\n' > "$H/.maestro/config.yaml"
chk "valor fora do vocabulário é ignorado (cai na detecção)" "$(perfil "$H")" "standalone (detectado: nada)"

echo "-- (2) HOME limpo, sem ~/.ponte e sem herdr: hooks saem 0 e calados"
H="$SB/h2"; P2="$SB/p2"; mkdir -p "$H" "$P2"
for h in session-start user-prompt-submit stop-turno pre-director-ask; do
  printf '{"session_id":"perfil-1","prompt":"oi","tool_name":"mcp__ponte__director_ask","cwd":"%s"}' "$P2" \
    | env -i HOME="$H" PATH="$SYS_PATH" CLAUDE_PROJECT_DIR="$P2" bash "$REPO/hooks/$h.sh" >/dev/null 2>"$SB/$h.err"
  chk "$h: exit 0" "$?" "0"
  chk "$h: stderr vazio" "$(wc -c < "$SB/$h.err" | tr -d ' ')" "0"
done
[[ ! -e "$H/.ponte" ]] && ok "nenhum hook criou ~/.ponte" || bad "algum hook criou ~/.ponte"

echo "-- (3) aceite: standalone sem prova do Spock; vulcan como hoje"
git_id() { git -C "$1" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "${@:2}"; }
export MAESTRO_HOME="$SB/home3"
source "$REPO/tests/lib/declare-order.sh"
nova_ordem() { # <dir> → projeto com a ordem 001 provada pelo recibo local (exige prova no yaml)
  local p="$1" of br
  mkdir -p "$p"; git -C "$p" init -q; git -C "$p" symbolic-ref HEAD refs/heads/main
  echo a > "$p/f.txt"; printf 'accept_require_proof: true\n' > "$p/.maestro.yaml"
  git_id "$p" add -A; git_id "$p" commit -qm base
  "$BIN" order --create --title "Perfil" --project "$p" --session c >/dev/null <<'BODY'
## Objetivo
aceite pelo perfil
BODY
  of="$p/.maestro/orders/001-perfil.md"; br=$(awk '/^branch:/ {print $2; exit}' "$of")
  declare_order "$p" 1 'true'
  git_id "$p" checkout -qb "$br"
  echo b >> "$p/f.txt"; git_id "$p" add f.txt; git_id "$p" commit -qm entrega
  "$BIN" evidence --record --label order-1 --project "$p" -- true >/dev/null
}
nova_ordem "$SB/p3v"
OUT=$(MAESTRO_PROFILE=vulcan "$BIN" order --accept 1 --project "$SB/p3v" --session dir-1 2>&1); RC=$?
[[ "$RC" != 0 && "$OUT" == *"prova ausente"* ]] && ok "vulcan: --accept sem prova do Spock é recusado (como hoje)" \
  || bad "vulcan: esperava recusa 'prova ausente', obtido rc=$RC: $OUT"
nova_ordem "$SB/p3s"
OUT=$(MAESTRO_PROFILE=standalone "$BIN" order --accept 1 --project "$SB/p3s" --session dir-1 2>&1); RC=$?
chk "standalone: --accept com o recibo local, sem prova do Spock → exit 0" "$RC" "0"
[[ "$OUT" == *"ACEITA"* ]] && ok "standalone: ordem ACEITA" || bad "standalone: saída $OUT"
ST=$(MAESTRO_PROFILE=standalone "$BIN" order --status 1 --project "$SB/p3s" --json 2>/dev/null | jq -r '.estado // "?"')
chk "standalone: --status deriva aceita" "$ST" "aceita"
ST=$(MAESTRO_PROFILE=vulcan "$BIN" order --status 1 --project "$SB/p3s" --json 2>/dev/null | jq -r '.estado // "?"')
[[ "$ST" != aceita ]] && ok "vulcan: o mesmo aceite sem prova não deriva aceita ($ST)" || bad "vulcan derivou aceita sem prova"

echo "-- (4) gate domain → gate local de plano no standalone"
export MAESTRO_HOME="$SB/home4"; mkdir -p "$MAESTRO_HOME/sessions"
P4="$SB/proj"; mkdir -p "$P4"
SOCK="$SB/ponte.sock"; : > "$SOCK"
printf '{"session_id":"dm-1","workflow":"feature","mode":"direct","brief":"essencia: chave; impacto: x; approach: pendente","domain":{"status":"pending","scope":".env","cleared":"","cleared_until":0,"requests":[{"domain":"security"}],"decisions":[]}}' \
  > "$MAESTRO_HOME/sessions/dm-1.json"
stop() { # <perfil> → SOUT/SRC; arquivo de gate em $MAESTRO_HOME/herdr/gates/w9_p9
  rm -rf "$MAESTRO_HOME/herdr"
  SOUT=$(printf '{"session_id":"dm-1","stop_hook_active":false}' | env HERDR_ENV=1 HERDR_PANE_ID=w9:p9 \
    HERDR_BIN_PATH="$FAKE_HERDR" PONTE_MCP_SOCKET="$SOCK" MAESTRO_PROFILE="$1" CLAUDE_PROJECT_DIR="$P4" \
    bash "$STOP" 2>/dev/null); SRC=$?
}
gv() { sed -n "s/^$1=\(.*\)$/\1/p" "$MAESTRO_HOME/herdr/gates/w9_p9" 2>/dev/null | head -1; }
stop vulcan
chk "vulcan: gate=domain" "$(gv gate)" "domain"
[[ "$SOUT" == *"director.ask"* ]] && ok "vulcan: pede o diretor pela Ponte" || bad "vulcan: stdout $SOUT"
stop standalone
chk "standalone: exit 0" "$SRC" "0"
chk "standalone: gate=plan (gate local)" "$(gv gate)" "plan"
[[ "$(gv message)" == "gate plan · proj · chave — Aprovo o plano?"* ]] && ok "standalone: pergunta local do plano" || bad "mensagem: $(gv message)"
[[ "$SOUT" != *"director"* ]] && ok "standalone: não pede diretor pela Ponte" || bad "standalone pediu diretor: $SOUT"
jq -c '.brief = "essencia: chave; impacto: x; approach: le a chave"' "$MAESTRO_HOME/sessions/dm-1.json" > "$SB/t" \
  && mv "$SB/t" "$MAESTRO_HOME/sessions/dm-1.json"
stop standalone
[[ ! -e "$MAESTRO_HOME/herdr/gates/w9_p9" ]] && ok "standalone: plano aprovado (approach) solta o gate" || bad "gate ficou: $(gv gate)"

if (( fail )); then echo "FALHOU: tests/cli/test-perfil.sh"; exit 1; fi
echo "OK: tests/cli/test-perfil.sh"
