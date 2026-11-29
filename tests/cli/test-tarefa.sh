#!/usr/bin/env bash
# wish_83 — conversa principal como despachante: `/tarefa` escreve a tarefa em
# .maestro/tarefas/ e chama `maestro run`; o hook UserPromptSubmit avisa o fim
# do run numa linha só; desligar o despacho volta ao fluxo de hoje, sem erro.
# Hermético: projeto em mktemp -d, `claude` falso por MAESTRO_CLAUDE_BIN.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$REPO/bin/maestro"
HOOK="$REPO/hooks/user-prompt-submit.sh"
CMD="$REPO/commands/tarefa.md"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MAESTRO_HOME="$tmp/home" MAESTRO_NO_UPDATE_CHECK=1 MAESTRO_RUN_POLL=0.2
unset MAESTRO_DESPACHO MAESTRO_OFF

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }

PROJ="$tmp/proj"; mkdir -p "$PROJ"
git -C "$PROJ" init -qb main
FAKE="$tmp/claude-falso"
cat > "$FAKE" <<'F'
#!/usr/bin/env bash
case "$2" in
  *MODO=falha*) exit 3 ;;
  *) printf '{"type":"result","subtype":"success","result":"feito"}\n'; exit 0 ;;
esac
F
chmod +x "$FAKE"
export MAESTRO_CLAUDE_BIN="$FAKE"

roda() { (cd "$PROJ" && "$BIN" run "$@"); }
estado() { cat "$PROJ/.maestro/runs/$1/estado" 2>/dev/null; }
espera() {
  local i=0
  while (( i < 50 )); do
    case "$(estado "$1")" in fila|rodando|"") sleep 0.2; i=$((i + 1)) ;; *) return 0 ;; esac
  done
  return 1
}
prompt() { # roda o hook como o Claude Code: payload no stdin, projeto em CLAUDE_PROJECT_DIR
  printf '{"session_id":"s1","prompt":"%s"}' "${1:-oi}" \
    | (cd "$tmp" && CLAUDE_PROJECT_DIR="$PROJ" bash "$HOOK" 2>/dev/null)
}

# ---------------------------------------------------------------------------
echo "-- /tarefa: o comando existe e manda chamar maestro run --tarefa"
# ---------------------------------------------------------------------------
[[ -f "$CMD" ]] && ok "commands/tarefa.md existe" || bad "commands/tarefa.md existe"
grep -q 'maestro run --tarefa' "$CMD" && ok "comando chama maestro run --tarefa" || bad "comando chama maestro run --tarefa"
grep -q 'maestro run --despacho' "$CMD" && ok "comando confere o despacho antes" || bad "comando confere o despacho antes"
grep -q 'Não\*\* leia o relatório' "$CMD" && ok "comando: estado ok não lê o relatório" \
  || bad "comando: estado ok não lê o relatório"
grep -q 'falhou` ou `estourou`: leia o relatório' "$CMD" && ok "comando: estado não ok lê o relatório" \
  || bad "comando: estado não ok lê o relatório"

# ---------------------------------------------------------------------------
echo "-- criação da tarefa: arquivo com fluxo, instruções e pronto; lança o run"
# ---------------------------------------------------------------------------
mkdir -p "$PROJ/.maestro/instrucoes"; printf 'tom seco\n' > "$PROJ/.maestro/instrucoes/tom.md"
id=$(roda --tarefa proposta --fluxo feature --pronto "proposta.md existe" --instrucoes tom.md -- escreva a proposta)
F="$PROJ/.maestro/tarefas/proposta.md"
[[ -f "$F" ]] && ok "escreve .maestro/tarefas/proposta.md" || bad "escreve .maestro/tarefas/proposta.md"
grep -qx 'fluxo: feature' "$F" && ok "tarefa tem fluxo" || bad "tarefa tem fluxo"
grep -qx 'instrucoes: \[tom.md\]' "$F" && ok "tarefa tem instruções" || bad "tarefa tem instruções"
grep -qx 'pronto: proposta.md existe' "$F" && ok "tarefa tem critério de pronto" || bad "tarefa tem critério de pronto"
grep -qx 'escreva a proposta' "$F" && ok "tarefa tem a descrição" || bad "tarefa tem a descrição"
[[ "$id" =~ ^[0-9]{8}T[0-9]{6}-[0-9]{5}$ ]] && ok "chama maestro run e imprime o id" || bad "imprime o id ($id)"
grep -q 'tom seco' "$PROJ/.maestro/runs/$id/brief.md" 2>/dev/null && ok "o run carrega a instrução nomeada" \
  || bad "o run carrega a instrução nomeada"
espera "$id" || bad "run terminou"

roda --tarefa proposta --fluxo feature --pronto x -- de novo >/dev/null 2>&1; rc=$?
chk "nome repetido recusa (exit 1)" "$rc" 1
roda --tarefa outra --fluxo inventado --pronto x -- algo >/dev/null 2>&1; rc=$?
chk "fluxo fora do enum recusa" "$rc" 1
roda --tarefa outra --fluxo fix -- algo >/dev/null 2>&1; rc=$?
chk "sem --pronto recusa" "$rc" 1
roda --tarefa '../fora' --fluxo fix --pronto x -- algo >/dev/null 2>&1; rc=$?
chk "nome com barra recusa" "$rc" 1
[[ ! -e "$PROJ/.maestro/tarefas/outra.md" && ! -e "$PROJ/.maestro/fora.md" ]] && ok "recusa não escreve arquivo" \
  || bad "recusa não escreve arquivo"

# ---------------------------------------------------------------------------
echo "-- aviso de fim: uma linha só no próximo prompt, e só uma vez"
# ---------------------------------------------------------------------------
out=$(prompt); rc=$?
chk "hook sai 0" "$rc" 0
chk "uma linha só" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1
chk "linha: id, estado e caminho do relatório" "$out" \
  "[maestro] run $id · ok · relatório: .maestro/runs/$id/relatorio.md (leia só se o dono pedir)"
(( $(printf '%s' "$out" | wc -c) <= 200 )) && ok "linha ≤ 200 bytes (orçamento do hook)" || bad "linha ≤ 200 bytes"
[[ -f "$PROJ/.maestro/runs/$id/relatorio.md" ]] && ok "o caminho do aviso existe" || bad "o caminho do aviso existe"
chk "segundo prompt não repete o aviso" "$(prompt)" ""
! grep -q 'escreva a proposta\|feito' <<<"$out" && ok "aviso não traz texto da tarefa nem do relatório" \
  || bad "aviso não traz texto da tarefa nem do relatório"

id2=$(roda "tarefa MODO=falha"); espera "$id2" || bad "run falho terminou"
out=$(prompt)
chk "estado não ok manda ler o relatório" "$out" \
  "[maestro] run $id2 · falhou · relatório: .maestro/runs/$id2/relatorio.md (não ok: leia o relatório)"
grep -Eq '^[^#]*\b(bun|src/)' "$HOOK" && bad "hook não chama Bun" || ok "hook não chama Bun"

# ---------------------------------------------------------------------------
echo "-- desligar o despacho: fluxo de hoje, sem erro"
# ---------------------------------------------------------------------------
chk "--despacho ligado" "$(roda --despacho)" ligado
id3=$(roda "tarefa três"); espera "$id3" || bad "run três terminou"
out=$(printf '{"prompt":"oi"}' | (cd "$tmp" && MAESTRO_OFF=1 CLAUDE_PROJECT_DIR="$PROJ" bash "$HOOK")); rc=$?
chk "MAESTRO_OFF=1: hook sai 0" "$rc" 0
chk "MAESTRO_OFF=1: sem aviso" "$out" ""
chk "MAESTRO_OFF=1: --despacho desligado" "$(MAESTRO_OFF=1 roda --despacho; echo "rc=$?")" $'desligado\nrc=0'
out=$(printf '{"prompt":"oi"}' | (cd "$tmp" && MAESTRO_DESPACHO=0 CLAUDE_PROJECT_DIR="$PROJ" bash "$HOOK")); rc=$?
chk "MAESTRO_DESPACHO=0: sem aviso, exit 0" "$out|$rc" "|0"
printf 'despacho=0\n' > "$PROJ/.maestro/run.conf"
out=$(prompt); rc=$?
chk "despacho=0 no run.conf: sem aviso, exit 0" "$out|$rc" "|0"
chk "despacho=0 no run.conf: --despacho desligado" "$(roda --despacho)" desligado
[[ ! -e "$PROJ/.maestro/runs/$id3/avisado" ]] && ok "desligado não consome o aviso" || bad "desligado não consome o aviso"
rm -f "$PROJ/.maestro/run.conf"
out=$(prompt)
[[ "$out" == "[maestro] run $id3 · ok ·"* ]] && ok "religado, o aviso pendente sai" || bad "religado, o aviso pendente sai ($out)"

out=$(printf '{"prompt":"oi"}' | (cd "$tmp" && bash "$HOOK"))
chk "projeto sem .maestro/runs: stdout vazio" "$out" ""

exit $fail
