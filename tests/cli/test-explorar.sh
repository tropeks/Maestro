#!/usr/bin/env bash
# tropeks/Maestro#79 — fluxo `explorar`: N propostas independentes comparadas,
# só por pedido explícito do dono (radar #08, item 5).
#
# Um bloco por critério da wish:
#   1. a tabela ganha `explorar` com `exploration: parallel`, n 3 e
#      `trigger: explicit`; fora da injeção, e o decide recusa sem o pedido;
#   2. propostas em subagentes de contexto separado, às cegas;
#   3. tabela comparativa (risco, custo, complexidade, reversibilidade,
#      evidência) com UMA recomendação;
#   4. `maestro delegation` conta as N delegações como started;
#   5. o retro mostra o custo da exploração separado dos outros fluxos.
# Isolamento: MAESTRO_HOME em mktemp -d; nunca toca o ~/.maestro real.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$REPO/bin/maestro"
UPS="$REPO/hooks/user-prompt-submit.sh"
PRE="$REPO/hooks/pre-agent.sh"
RT="$REPO/config/routing-table.yaml"
CMD="$REPO/commands/explorar.md"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export MAESTRO_HOME="$TMP/home"
mkdir -p "$MAESTRO_HOME/logs" "$MAESTRO_HOME/sessions"
NEUTRO="$TMP/neutro"; mkdir -p "$NEUTRO"; export CLAUDE_PROJECT_DIR="$NEUTRO"
export MAESTRO_CLAUDE_PROJECTS="$TMP/claude-projects"
unset CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID MAESTRO_SESSION_ID
LOG="$MAESTRO_HOME/logs/routing.jsonl"

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }
tem() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 (sem '$2' em: $3)"; fi; }
nao() { if grep -qF -- "$2" <<<"$3"; then bad "$1 ('$2' presente)"; else ok "$1"; fi; }

command -v jq >/dev/null || { echo "FAIL jq ausente"; exit 1; }
command -v bun >/dev/null || { echo "SKIP bun ausente (decide e doctor precisam dele)"; exit 0; }

prompt() { # prompt <sid> <texto> → OUT (stdout do hook), RC
  OUT=$(jq -nc --arg s "$1" --arg p "$2" '{session_id: $s, prompt: $p}' | "$UPS" 2>/dev/null); RC=$?
}
decide() { # decide <sid> <mode> [agents] → OUT, RC
  local a=(); [[ -n "${3:-}" ]] && a=(--agents "$3")
  OUT=$("$BIN" decide --session "$1" --workflow explorar --mode "$2" "${a[@]}" 2>&1); RC=$?
}

echo "-- critério 1: a tabela ganha explorar, só por pedido explícito"
wf=$(bun -e 'const y = Bun.YAML.parse(require("fs").readFileSync(process.argv[1], "utf8")); console.log(JSON.stringify(y.workflows.explorar))' "$RT")
chk "exploration: parallel" "$(jq -r .exploration <<<"$wf")" "parallel"
chk "n padrão 3" "$(jq -r .n <<<"$wf")" "3"
chk "trigger: explicit" "$(jq -r .trigger <<<"$wf")" "explicit"
nao "nenhuma rota leva a explorar (o roteador não o escolhe)" "workflow: explorar}" "$(sed -n '/^routes:/,/^[a-z_]*:/p' "$RT")"

d=$("$BIN" doctor 2>&1)
tem "doctor aceita o schema" "routing-table.yaml: schema válido" "$d"
for mut in 's/ n: 3,/ n: 9,/' 's/, trigger: explicit//'; do
  cp -a "$REPO" "$TMP/rep"; rm -rf "$TMP/rep/.git"
  sed -i "/^  explorar:/$mut" "$TMP/rep/config/routing-table.yaml"
  d=$("$TMP/rep/bin/maestro" doctor 2>&1)
  tem "doctor reprova a mutação $mut" "FAIL routing-table.yaml: schema válido" "$d"
  rm -rf "$TMP/rep"
done

inj=$(jq -nc '{session_id: "inj-1", source: "startup"}' | "$REPO/hooks/session-start.sh" 2>/dev/null)
tem "a injeção traz o catálogo de workflows" "codereview:" "$inj"
nao "explorar fica fora do catálogo injetado" "explorar" "$inj"

prompt s-auto "vamos explorar o código e corrigir o bug"
chk "prompt comum sai 0" "$RC" "0"
chk "e não deixa marca de pedido" "$(ls "$MAESTRO_HOME/pedidos" 2>/dev/null | grep -c s-auto)" "0"
decide s-auto subagent engenheiro
chk "decide sem pedido → exit 1" "$RC" "1"
tem "e diz por quê" "só abre por pedido explícito do dono" "$OUT"
chk "nenhum decision record gravado" "$(ls "$MAESTRO_HOME/sessions" | grep -c '^s-auto')" "0"

prompt s-slash "/maestro:explorar qual fila usar para os eventos"
chk "/maestro:explorar deixa a marca" "$(ls "$MAESTRO_HOME/pedidos")" "s-slash.explorar"
chk "e não injeta nada (o comando já carrega o procedimento)" "$OUT" ""
prompt s-tag "preciso decidir o banco #explorar"
tem "#explorar deixa a marca" "s-tag.explorar" "$(ls "$MAESTRO_HOME/pedidos")"
chk "e injeta só a linha fixa" "$OUT" "[maestro] pedido explícito de exploração: siga /maestro:explorar (commands/explorar.md)"
prompt s-out "/explorarX não é o comando"
chk "/explorarX não conta como pedido" "$(ls "$MAESTRO_HOME/pedidos" | grep -c s-out)" "0"

echo "-- critério 2: propostas em subagentes separados, às cegas"
decide s-slash direct
chk "mode direct recusado (exit 1)" "$RC" "1"
tem "e diz que exige subagentes" "exige subagentes" "$OUT"
decide s-slash subagent engenheiro
chk "decide com pedido → exit 0" "$RC" "0"
tem "decide avisa: 3 propostas, nenhuma vê a outra" "3 propostas em paralelo, uma por subagente, nenhuma vê a outra" "$OUT"
c=$(cat "$CMD")
tem "procedimento: disparo na mesma mensagem" "Na **mesma mensagem**, dispare N chamadas do Agent" "$c"
tem "procedimento: cada uma é um contexto separado" "Cada
uma é um contexto separado" "$c"
tem "procedimento: nenhum prompt cita outra proposta" "Nenhum prompt cita outra proposta" "$c"

echo "-- critério 3: tabela comparativa e uma recomendação"
tem "colunas da tabela" "| proposta | risco | custo | complexidade | reversibilidade | evidência |" "$c"
tem "uma recomendação" "**uma** recomendação" "$c"
tem "quem compara não escreveu nenhuma" "subagent_type: maestro:revisor" "$c"

echo "-- critério 4: maestro delegation conta as N delegações como started"
for i in 1 2 3; do
  printf '{"session_id":"s-slash","tool_name":"Agent","tool_input":{"subagent_type":"maestro:engenheiro","prompt":"proposta %s"}}' "$i" | "$PRE" 2>/dev/null
done
dl=$("$BIN" delegation --session s-slash 2>&1)
tem "planned: 1 (o decide)" "planned : 1" "$dl"
tem "started: 3 (uma por proposta)" "started : 3" "$dl"

echo "-- critério 5: custo da exploração separado no retro"
TS=$(date -Iseconds)
cat > "$LOG" <<J
{"ts":"$TS","event":"outcome","session_id":"f1","outcome":"accepted","workflow":"fix","model":"sonnet","tokens":"1000"}
{"ts":"$TS","event":"outcome","session_id":"e1","outcome":"accepted","workflow":"explorar","model":"opus","tokens":"9000"}
{"ts":"$TS","event":"outcome","session_id":"e2","outcome":"killed","workflow":"explorar","tokens":"3000"}
J
r=$("$BIN" retro --days 7)
l=$(grep -F -- '-- custo da exploração' <<<"$r")
chk "linha própria com rodadas, total e média" "$l" "-- custo da exploração: 2 rodada(s), 12000 tokens, média 6000"
a=$(grep -F -- '-- custo por tarefa aceita' <<<"$r")
tem "custo por tarefa aceita fica só com os outros fluxos" "1 aceita(s), média 1000 tokens" "$a"
nao "explorar não entra no por fluxo" "explorar" "$a"
: > "$LOG"; echo '{"ts":"'"$TS"'","event":"outcome","session_id":"f1","outcome":"accepted","workflow":"fix","tokens":"5"}' > "$LOG"
tem "sem rodada: diz nenhuma, nunca zero" "-- custo da exploração: nenhuma rodada na janela" "$("$BIN" retro --days 7)"

exit "$fail"
