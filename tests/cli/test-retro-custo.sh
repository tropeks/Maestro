#!/usr/bin/env bash
# tropeks/Maestro#78 — `maestro retro` mostra o custo em tokens por tarefa aceita
# (INTENT v7, Resultado; radar #08 item 7: a métrica que decide modelo é custo
# por tarefa ACEITA, não custo por token).
#
# O que este teste protege: (1) a linha "custo por tarefa aceita" com tokens
# inteiros por fluxo e por modelo; (2) o custo das tentativas não aceitas
# (killed, rework, reverted) da MESMA ordem entra na aceita que veio depois, e
# o retro diz quantas foram; (3) sem dado na janela a linha diz "sem dado",
# nunca zero; (4) só inteiros: o record recusa tokens com fração e o log recusa
# valor que não é dígito; (5) os números conferem contra um log sintético.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$REPO/bin/maestro"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MAESTRO_HOME="$tmp/home"
NEUTRO="$tmp/neutro"; mkdir -p "$NEUTRO"; export CLAUDE_PROJECT_DIR="$NEUTRO"
# Nenhum transcrito real entra no teste: a medida automática lê daqui.
export MAESTRO_CLAUDE_PROJECTS="$tmp/claude-projects"
unset CLAUDE_CODE_SESSION_ID

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }
tem() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 (sem '$2' em: $3)"; fi; }

command -v jq >/dev/null || { echo "FAIL jq ausente"; exit 1; }

LOG="$MAESTRO_HOME/logs/routing.jsonl"
mkdir -p "$MAESTRO_HOME/logs"
linha_custo() { grep -F -- '-- custo por tarefa aceita' <<<"$1"; }

echo "-- critério 3: sem dado de custo na janela, a linha diz 'sem dado'"
TS=$(date -Iseconds)
cat > "$LOG" <<J
{"ts":"$TS","event":"decision","session_id":"s0","workflow":"fix","mode":"direct"}
{"ts":"$TS","event":"outcome","session_id":"s0","outcome":"accepted"}
J
out=$("$BIN" retro --days 7); rc=$?
chk "retro → exit 0" "$rc" "0"
l=$(linha_custo "$out")
tem "linha existe e diz 'sem dado'" "custo por tarefa aceita: sem dado" "$l"
grep -q ': 0' <<<"$l" && bad "sem dado não pode virar zero ($l)" || ok "e nenhum zero inventado"
tem "o aceite sem medida é contado" "1 aceite(s) sem medida" "$l"

echo "-- critérios 1, 2 e 5: log sintético, números conferidos"
# Ordem 7: rework (1000) + killed (500) somam na aceita seguinte (3000) → 4500, fix/sonnet.
# Ordem 9: aceita sozinha (2000), feature/opus.
# Sem ordem: aceita (600), fix/sonnet; rework sem ordem (100) não tem a quem somar.
# Ordem 12: reverted (700) sem aceita depois: fica de fora e é contado.
# Fora da janela (30 dias atrás): aceita de 99999 que não pode aparecer.
OLD=$(date -Iseconds -d '-30 days')
T1=$(date -Iseconds -d '-3 hours'); T2=$(date -Iseconds -d '-2 hours'); T3=$(date -Iseconds -d '-1 hours')
cat > "$LOG" <<J
{"ts":"$OLD","event":"outcome","session_id":"v0","outcome":"accepted","workflow":"fix","model":"sonnet","tokens":"99999","n":"7"}
{"ts":"$T1","event":"outcome","session_id":"a1","outcome":"rework","workflow":"fix","model":"sonnet","tokens":"1000","n":"7"}
{"ts":"$T1","event":"outcome","session_id":"b1","outcome":"reverted","workflow":"fix","model":"haiku","tokens":"700","n":"12"}
{"ts":"$T2","event":"outcome","session_id":"a2","outcome":"killed","workflow":"fix","model":"sonnet","tokens":"500","n":"7"}
{"ts":"$T2","event":"outcome","session_id":"c1","outcome":"rework","workflow":"fix","model":"sonnet","tokens":"100"}
{"ts":"$T3","event":"outcome","session_id":"a3","outcome":"accepted","workflow":"fix","model":"sonnet","tokens":"3000","n":"7"}
{"ts":"$T3","event":"outcome","session_id":"d1","outcome":"accepted","workflow":"feature","model":"opus","tokens":"2000","n":"9"}
{"ts":"$T3","event":"outcome","session_id":"e1","outcome":"accepted","workflow":"fix","model":"sonnet","tokens":"600"}
J
out=$("$BIN" retro --days 7); rc=$?
chk "retro → exit 0" "$rc" "0"
l=$(linha_custo "$out")
# 3 aceitas: 4500 + 2000 + 600 = 7100 → média 2366 (inteiro, divisão para baixo)
tem "total de aceitas e média inteira" "custo por tarefa aceita: 3 aceita(s), média 2366 tokens" "$l"
# fix: (4500 + 600) / 2 = 2550 · feature: 2000
tem "por fluxo" "por fluxo: feature: 2000 (1) · fix: 2550 (2)" "$l"
# opus: 2000 · sonnet: (4500 + 600) / 2 = 2550
tem "por modelo" "por modelo: opus: 2000 (1) · sonnet: 2550 (2)" "$l"
tem "não aceitas somadas na aceita da mesma ordem" "não aceitas somadas: 2" "$l"
tem "não aceitas sem aceita depois na ordem" "sem aceita depois: 2" "$l"
grep -q '99999' <<<"$out" && bad "evento fora da janela entrou ($l)" || ok "evento fora da janela fica de fora"
grep -qE '[0-9]\.[0-9]' <<<"$l" && bad "a linha tem número com fração ($l)" || ok "só inteiros na linha"

echo "-- critério 4: valor não inteiro no log não entra na conta"
cat > "$LOG" <<J
{"ts":"$T3","event":"outcome","session_id":"f1","outcome":"accepted","workflow":"fix","model":"sonnet","tokens":"12.5"}
J
l=$(linha_custo "$("$BIN" retro --days 7)")
tem "tokens com fração = sem medida, não número" "custo por tarefa aceita: sem dado" "$l"

echo "-- outcome grava tokens, modelo e ordem no record e no log (fim a fim)"
if command -v bun >/dev/null; then
  : > "$LOG"
  "$BIN" decide --session g1 --workflow fix --mode direct >/dev/null 2>&1
  REC="$MAESTRO_HOME/sessions/g1.json"
  "$BIN" outcome --session g1 rework --tokens 800 --model haiku --order 5 >/dev/null 2>&1; rc=$?
  chk "outcome rework --tokens/--model/--order → exit 0" "$rc" "0"
  "$BIN" decide --session g2 --workflow fix --mode direct >/dev/null 2>&1
  "$BIN" outcome --session g2 accepted --tokens 1200 --model haiku --order 5 >/dev/null 2>&1; rc=$?
  chk "outcome accepted na mesma ordem → exit 0" "$rc" "0"
  chk "record guarda tokens como NÚMERO inteiro" "$(jq -r '.tokens | type' "$MAESTRO_HOME/sessions/g2.json")" "number"
  chk "record guarda modelo e ordem" "$(jq -r '"\(.model) \(.order)"' "$MAESTRO_HOME/sessions/g2.json")" "haiku 5"
  chk "o log leva fluxo, modelo, tokens e ordem" \
    "$(jq -r 'select(.session_id == "g2" and .event == "outcome") | "\(.workflow) \(.model) \(.tokens) \(.n)"' "$LOG")" \
    "fix haiku 1200 5"
  l=$(linha_custo "$("$BIN" retro --days 7)")
  tem "fim a fim: 800 + 1200 na aceita" "1 aceita(s), média 2000 tokens · por fluxo: fix: 2000 (1)" "$l"
  out=$("$BIN" doctor 2>&1 | grep 'decision records')
  grep -q 'decision records: .*válido' <<<"$out" && ok "doctor aceita o record com tokens/model/order" || bad "doctor ($out)"

  "$BIN" outcome --session g1 accepted --tokens 1.5 >/dev/null 2>&1; rc=$?
  chk "--tokens com fração → exit 1" "$rc" "1"
  "$BIN" outcome --session g1 accepted --model gpt >/dev/null 2>&1; rc=$?
  chk "--model fora do enum → exit 1" "$rc" "1"
  "$BIN" outcome --session g1 accepted --order 0 >/dev/null 2>&1; rc=$?
  chk "--order 0 → exit 1" "$rc" "1"

  # Sem --tokens, o desfecho mede do transcrito (mesma função do recibo, ordem 067).
  TD="$MAESTRO_CLAUDE_PROJECTS/$(printf '%s' "$NEUTRO" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$TD"
  printf '%s\n' '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"output_tokens":20,"cache_creation_input_tokens":30,"cache_read_input_tokens":40}}}' > "$TD/x.jsonl"
  "$BIN" decide --session g3 --workflow fix --mode direct >/dev/null 2>&1
  "$BIN" outcome --session g3 accepted >/dev/null 2>&1
  chk "sem --tokens, mede do transcrito (10+20+30+40)" "$(jq -r '.tokens' "$MAESTRO_HOME/sessions/g3.json")" "100"
  rm -rf "$TD"

  # O schema do record é o guardião do inteiro: fração escrita à mão reprova no doctor.
  jq '.tokens = 12.5' "$REC" > "$REC.t" && mv "$REC.t" "$REC"
  out=$("$BIN" doctor 2>&1 | grep 'decision records')
  grep -q 'inválido(s): g1.json' <<<"$out" && ok "record com tokens 12.5 reprova no schema" || bad "schema aceitou fração ($out)"
  jq '.tokens = 800 | del(.outcome) | del(.outcome_ts)' "$REC" > "$REC.t" && mv "$REC.t" "$REC"
  out=$("$BIN" doctor 2>&1 | grep 'decision records')
  grep -q 'inválido(s): g1.json' <<<"$out" && ok "tokens sem desfecho reprova (custo órfão)" || bad "schema aceitou tokens sem outcome ($out)"
else
  echo "skip fim a fim: bun ausente (decide precisa)"
fi

exit "$fail"
