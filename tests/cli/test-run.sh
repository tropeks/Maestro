#!/usr/bin/env bash
# wish_81 — `maestro run`: gerente headless, uma tarefa por run, contexto limpo
# (INTENT v7). wish_82 — o run carrega só a instrução que a tarefa nomeia, com
# teto de tokens e --dry-run. Um `claude` falso (MAESTRO_CLAUDE_BIN) cobre lançar, terminar,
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
echo "-- instruções: o run recebe só as que a tarefa nomeia, mais o resumo do INTENT"
# ---------------------------------------------------------------------------
rm -f "$PROJ/.maestro/run.conf"
mkdir -p "$PROJ/.maestro/instrucoes" "$PROJ/.maestro/tarefas"
printf 'INSTRUCAO-PROPOSTA\n' > "$PROJ/.maestro/instrucoes/proposta.md"
printf 'INSTRUCAO-TOM\n'      > "$PROJ/.maestro/instrucoes/tom.md"
printf 'INSTRUCAO-OUTRA\n'    > "$PROJ/.maestro/instrucoes/outra.md"
cat > "$PROJ/.maestro/INTENT.md" <<'I'
<!-- maestro-intent v1
version: 3
-->
# Direção
## Problema
- PROBLEMA-UM
- PROBLEMA-DOIS
## Resultado
- RESULTADO-UM
I
printf 'escreva a proposta MODO=ok\ninstrucoes: [proposta.md, tom.md]\n' > "$PROJ/.maestro/tarefas/proposta.md"
rm -f "$PROJ"/argv.*
id=$(roda proposta); espera "$id" 10 || bad "run com instruções terminou"
chk "run com instruções ok" "$(estado "$id")" ok
brief=$(cat "$PROJ/.maestro/runs/$id/brief.md")
grep -q 'INSTRUCAO-PROPOSTA' <<<"$brief" && grep -q 'INSTRUCAO-TOM' <<<"$brief" \
  && ok "brief leva as instruções nomeadas" || bad "brief leva as instruções nomeadas"
grep -q 'INSTRUCAO-OUTRA' <<<"$brief" && bad "brief sem instrução não nomeada" || ok "brief sem instrução não nomeada"
grep -q 'INTENT do projeto, v3' <<<"$brief" && grep -q 'Problema: PROBLEMA-UM' <<<"$brief" \
  && grep -q 'Resultado: RESULTADO-UM' <<<"$brief" && ok "brief leva o resumo do INTENT" || bad "brief leva o resumo do INTENT"
grep -q 'PROBLEMA-DOIS' <<<"$brief" && bad "resumo é só o primeiro item" || ok "resumo é só o primeiro item"
grep -q 'INSTRUCAO-PROPOSTA' <(cat "$PROJ"/argv.*) && ok "claude recebe o brief com a instrução" \
  || bad "claude recebe o brief com a instrução"
id=$(roda "tarefa inline MODO=ok"); espera "$id" 10 || bad "run sem instrucoes terminou"
grep -q 'INSTRUCAO-' "$PROJ/.maestro/runs/$id/brief.md" && bad "sem instrucoes: nenhuma instrução" \
  || ok "sem instrucoes: nenhuma instrução"
n0=$(find "$PROJ/.maestro/runs" -mindepth 1 -maxdepth 1 -type d | wc -l)
out=$(roda $'x MODO=ok\ninstrucoes: [falta.md]' 2>&1); rc=$?
chk "instrução inexistente sai 1" "$rc" 1
grep -q 'instrucoes/falta.md' <<<"$out" && ok "diz qual instrução falta" || bad "diz qual instrução falta ($out)"
roda $'x MODO=ok\ninstrucoes: [../segredo.md]' >/dev/null 2>&1; chk "nome com barra sai 1" "$?" 1
chk "recusa não cria run" "$(find "$PROJ/.maestro/runs" -mindepth 1 -maxdepth 1 -type d | wc -l)" "$n0"

# ---------------------------------------------------------------------------
echo "-- teto de tokens: acima recusa antes de lançar, diz quanto e onde"
# ---------------------------------------------------------------------------
head -c 40000 /dev/zero | tr '\0' 'a' > "$PROJ/.maestro/instrucoes/grande.md"   # 10000 tokens
printf 'grande MODO=ok\ninstrucoes: [tom.md, grande.md]\n' > "$PROJ/.maestro/tarefas/grande.md"
rm -f "$PROJ"/argv.*
out=$(roda grande 2>&1); rc=$?
chk "acima do teto sai 1" "$rc" 1
grep -q 'passou o teto de 8000' <<<"$out" && ok "teto padrão 8000" || bad "teto padrão 8000 ($out)"
grep -q 'estourou em .maestro/instrucoes/grande.md' <<<"$out" && ok "diz de qual arquivo" || bad "diz de qual arquivo"
grep -Eq 'tokens passou o teto de 8000 em [0-9]+' <<<"$out" && ok "diz quanto passou" || bad "diz quanto passou"
# a parte leva o cabeçalho "## Instrução: grande.md" + linha em branco antes do conteúdo
hb=$(printf '## Instrução: grande.md\n\n' | wc -c); gb=$((hb + 40000)); gt=$(( (gb + 3) / 4 ))
grep -Eq "^\\.maestro/instrucoes/grande\\.md +$gb +$gt\$" <<<"$out" && ok "conta (bytes+3)/4 inteiro" \
  || bad "conta (bytes+3)/4 inteiro ($out)"
ls "$PROJ"/argv.* >/dev/null 2>&1 && bad "nada lançado acima do teto" || ok "nada lançado acima do teto"
chk "acima do teto não cria run" "$(find "$PROJ/.maestro/runs" -mindepth 1 -maxdepth 1 -type d | wc -l)" "$n0"
id=$(MAESTRO_RUN_TOKENS=20000 roda grande); espera "$id" 10 || bad "teto maior terminou"
chk "teto por env deixa passar" "$(estado "$id")" ok
printf 'tokens=20000\n' > "$PROJ/.maestro/run.conf"
id=$(roda grande); espera "$id" 10 || bad "teto do run.conf terminou"
chk "teto por run.conf deixa passar" "$(estado "$id")" ok
rm -f "$PROJ/.maestro/run.conf"

# ---------------------------------------------------------------------------
echo "-- --dry-run: mostra arquivo e tamanho, não lança nada"
# ---------------------------------------------------------------------------
n0=$(find "$PROJ/.maestro/runs" -mindepth 1 -maxdepth 1 -type d | wc -l)
rm -f "$PROJ"/argv.*
out=$(roda --dry-run proposta); rc=$?
chk "dry-run sai 0" "$rc" 0
for f in .maestro/tarefas/proposta.md .maestro/instrucoes/proposta.md .maestro/instrucoes/tom.md \
         '.maestro/INTENT.md (resumo)'; do
  grep -qF "$f" <<<"$out" && ok "dry-run lista $f" || bad "dry-run lista $f ($out)"
done
grep -Eq '^\.maestro/instrucoes/tom\.md +[0-9]+ +[0-9]+$' <<<"$out" && ok "dry-run mostra bytes e tokens" \
  || bad "dry-run mostra bytes e tokens"
grep -q 'outra.md' <<<"$out" && bad "dry-run sem instrução não nomeada" || ok "dry-run sem instrução não nomeada"
ls "$PROJ"/argv.* >/dev/null 2>&1 && bad "dry-run não lança" || ok "dry-run não lança"
chk "dry-run não cria run" "$(find "$PROJ/.maestro/runs" -mindepth 1 -maxdepth 1 -type d | wc -l)" "$n0"
out=$(roda --dry-run grande 2>&1); rc=$?
chk "dry-run acima do teto sai 1" "$rc" 1
grep -q 'Nada foi lançado' <<<"$out" && ok "dry-run acima do teto avisa" || bad "dry-run acima do teto avisa"

# ---------------------------------------------------------------------------
echo "-- --sem-claude-usuario: o run não herda ~/.claude"
# ---------------------------------------------------------------------------
rm -f "$PROJ"/argv.*
id=$(roda --sem-claude-usuario "tarefa MODO=ok"); espera "$id" 10 || bad "sem usuário terminou"
argv=$(cat "$PROJ"/argv.*)
grep -qx -- '--setting-sources' <<<"$argv" && grep -qx -- 'project,local' <<<"$argv" \
  && ok "passa --setting-sources project,local" || bad "passa --setting-sources project,local"
rm -f "$PROJ"/argv.*
id=$(roda "tarefa MODO=ok"); espera "$id" 10 || bad "padrão terminou"
grep -qx -- '--setting-sources' <(cat "$PROJ"/argv.*) && bad "padrão herda (sem a flag)" || ok "padrão herda (sem a flag)"
grep -q 'sem-claude-usuario' "$REPO/docs/PRIMEIROS-PASSOS.md" && ok "PRIMEIROS-PASSOS cita a opção" \
  || bad "PRIMEIROS-PASSOS cita a opção"

# ---------------------------------------------------------------------------
echo "-- uso"
# ---------------------------------------------------------------------------
roda --relatorio '../x' >/dev/null 2>&1; chk "id inválido sai 1" "$?" 1
roda --relatorio 'naoexiste' >/dev/null 2>&1; chk "run sem relatório sai 1" "$?" 1

exit $fail
