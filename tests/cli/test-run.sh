#!/usr/bin/env bash
# wish_81 — `maestro run`: gerente headless, uma tarefa por run, contexto limpo
# (INTENT v7). Um `claude` falso (MAESTRO_CLAUDE_BIN) cobre lançar, terminar,
# falhar, estourar (turnos e tempo) e fila. Hermético: projeto em mktemp -d.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$REPO/bin/maestro"

tmp=$(mktemp -d)
trap 'pkill -f "[c]laude-falso" 2>/dev/null; rm -rf "$tmp"' EXIT
export MAESTRO_HOME="$tmp/home" MAESTRO_NO_UPDATE_CHECK=1 MAESTRO_RUN_POLL=0.2

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }

PROJ="$tmp/proj"; mkdir -p "$PROJ/.claude"
git -C "$PROJ" init -qb main
printf '{"permissions":{"allow":["Read","Bash(git status:*)"]}}\n' > "$PROJ/.claude/settings.json"

FAKE="$tmp/claude-falso"
cat > "$FAKE" <<'F'
#!/usr/bin/env bash
# claude falso: o modo vem do brief (-p "<texto>"); grava argv e cwd
printf '%s\n' "$@" > "$PWD/argv.$$"; printf '%s\n' "$PWD" > "$PWD/cwd.$$"
brief="$2"
case "$brief" in
  *MODO=ok*)     printf '{"type":"result","subtype":"success","result":"fiz a tarefa\\nartefato: a.txt"}\n'; exit 0 ;;
  *MODO=falha*)  printf 'segredo-do-transcrito\n'; exit 3 ;;
  *MODO=turnos*) printf '{"type":"result","subtype":"error_max_turns"}\n'; exit 1 ;;
  *MODO=tempo*)  sleep 60; exit 0 ;;
  *MODO=lento*)  sleep 2; printf '{"type":"result","subtype":"success","result":"lento ok"}\n'; exit 0 ;;
esac
exit 9
F
chmod +x "$FAKE"
export MAESTRO_CLAUDE_BIN="$FAKE"

estado() { cat "$PROJ/.maestro/runs/$1/estado" 2>/dev/null; }
espera() { # <id> <segundos> — até sair de fila/rodando
  local i=0 lim=$(( $2 * 5 ))
  while (( i < lim )); do
    case "$(estado "$1")" in fila|rodando|"") sleep 0.2; i=$((i + 1)) ;; *) return 0 ;; esac
  done
  return 1
}
roda() { (cd "$PROJ" && "$BIN" run "$@"); }

# ---------------------------------------------------------------------------
echo "-- lançar volta na hora com o id; terminar escreve o relatório"
# ---------------------------------------------------------------------------
t0=$SECONDS
id=$(roda "tarefa MODO=ok")
(( SECONDS - t0 <= 2 )) && ok "volta na hora" || bad "volta na hora ($((SECONDS - t0)) s)"
[[ "$id" =~ ^[0-9]{8}T[0-9]{6}-[0-9]{5}$ ]] && ok "imprime só o id" || bad "imprime só o id ($id)"
espera "$id" 10 || bad "run ok terminou"
chk "estado ok" "$(estado "$id")" ok
rel=$(roda --relatorio "$id")
grep -q 'fiz a tarefa' <<<"$rel" && ok "relatório traz o resumo" || bad "relatório traz o resumo"
grep -q "transcrito: .maestro/runs/$id/transcrito.jsonl" <<<"$rel" && ok "relatório aponta o transcrito" \
  || bad "relatório aponta o transcrito"
(( $(wc -l <<<"$rel") <= 20 )) && ok "relatório ≤ 20 linhas" || bad "relatório ≤ 20 linhas"
grep -q '"type":"result"' "$PROJ/.maestro/runs/$id/transcrito.jsonl" && ok "transcrito fica no run" \
  || bad "transcrito fica no run"
argv=$(cat "$PROJ"/argv.* | head -n 40)
chk "cwd do claude = projeto" "$(cat "$PROJ"/cwd.* | head -n1)" "$PROJ"
grep -qx -- '-p' <<<"$argv" && ok "lança claude -p" || bad "lança claude -p"
grep -qx -- 'Read,Bash(git status:\*)' <<<"$argv" && ok "usa permissions.allow do projeto" \
  || bad "usa permissions.allow do projeto"
grep -q -- '--dangerously-skip-permissions' <<<"$argv" && bad "nunca skip-permissions" || ok "nunca skip-permissions"
grep -v '^[[:space:]]*#' "$REPO/lib/cmd-run.sh" | grep -q -- '--dangerously' \
  && bad "lib sem a flag fora de comentário" || ok "lib sem a flag fora de comentário"
chk ".gitignore dos runs" "$(cat "$PROJ/.maestro/runs/.gitignore")" '*'

# ---------------------------------------------------------------------------
echo "-- falhar: estado falhou, motivo no relatório, transcrito fora da saída"
# ---------------------------------------------------------------------------
id=$(roda "tarefa MODO=falha"); espera "$id" 10 || bad "run falha terminou"
chk "estado falhou" "$(estado "$id")" falhou
rel=$(roda --relatorio "$id")
grep -q 'motivo: claude saiu com 3' <<<"$rel" && ok "motivo da falha" || bad "motivo da falha ($rel)"
grep -q 'segredo-do-transcrito' <<<"$rel" && bad "transcrito nunca no relatório" || ok "transcrito nunca no relatório"

# ---------------------------------------------------------------------------
echo "-- estourar: teto de turnos e teto de tempo"
# ---------------------------------------------------------------------------
id=$(MAESTRO_RUN_TURNOS=3 roda "tarefa MODO=turnos"); espera "$id" 10 || bad "run turnos terminou"
chk "turnos → estourou" "$(estado "$id")" estourou
grep -q 'motivo: teto de turnos (3)' "$PROJ/.maestro/runs/$id/relatorio.md" && ok "motivo turnos" || bad "motivo turnos"
grep -qx -- '3' <(cat "$PROJ"/argv.*) && ok "--max-turns repassado" || bad "--max-turns repassado"
id=$(MAESTRO_RUN_SEGUNDOS=1 roda "tarefa MODO=tempo"); espera "$id" 15 || bad "run tempo terminou"
chk "tempo → estourou" "$(estado "$id")" estourou
grep -q 'motivo: teto de tempo (1 s)' "$PROJ/.maestro/runs/$id/relatorio.md" && ok "motivo tempo" || bad "motivo tempo"
pgrep -f 'sleep 60' >/dev/null && bad "processo encerrado" || ok "processo encerrado"

# ---------------------------------------------------------------------------
echo "-- fila: acima do teto entra em fila e sai sozinho"
# ---------------------------------------------------------------------------
printf 'teto=1\n' > "$PROJ/.maestro/run.conf"
a=$(roda "a MODO=lento"); sleep 0.3; b=$(roda "b MODO=lento"); sleep 0.6
chk "primeiro rodando" "$(estado "$a")" rodando
chk "segundo em fila" "$(estado "$b")" fila
st=$(roda --status)
grep -q "$b  fila" <<<"$st" && ok "--status mostra a fila" || bad "--status mostra a fila ($st)"
espera "$b" 15 || bad "fila andou"
chk "fila saiu sozinha" "$(estado "$b")" ok
chk "primeiro terminou" "$(estado "$a")" ok

# ---------------------------------------------------------------------------
echo "-- uso"
# ---------------------------------------------------------------------------
roda --relatorio '../x' >/dev/null 2>&1; chk "id inválido sai 1" "$?" 1
roda --relatorio 'naoexiste' >/dev/null 2>&1; chk "run sem relatório sai 1" "$?" 1

exit $fail
