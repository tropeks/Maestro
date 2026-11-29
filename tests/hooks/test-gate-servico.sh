#!/usr/bin/env bash
# wish tropeks/Maestro#77 (INTENT v7) — gate do projeto de serviço.
# Projeto com `project_type: servico` em `.maestro/project.yaml` (gravado pelo
# `maestro init`) edita documento e planilha sem decision record; o projeto
# `codigo` (padrão) segue com a allowlist de hoje; a denylist universal vale
# nos dois. Hermético: MAESTRO_HOME e projetos em mktemp -d, gate em block.
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
GATE="$REPO/hooks/pre-tool-gate.sh"
BIN="$REPO/bin/maestro"
source "$REPO/tests/lib/env-clean.sh"
maestro_env_clean_inherit
source "$REPO/tests/lib/latency.sh"

fail=0
ok()  { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }
chk() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 (esperado '$3', obtido '$2')"; fi; }

SB=$(mktemp -d)
trap 'rm -rf "$SB"' EXIT
export MAESTRO_HOME="$SB/home" MAESTRO_NO_UPDATE_CHECK=1
mkdir -p "$MAESTRO_HOME/sessions" "$MAESTRO_HOME/logs"

SERV=".docx .xlsx .csv .pptx .pdf .json .md .txt"
policy() { # [allow_ext_servico] — política compilada como o session-start grava
  {
    printf 'MAESTRO_GATE_MODE="block"\n'
    printf 'MAESTRO_GATE_ALLOW_EXT=".md .txt"\nMAESTRO_GATE_ALLOW_PATHS=".maestro/ docs/"\n'
    printf 'MAESTRO_GATE_DENY_PATHS=".claude/ .github/workflows/"\nMAESTRO_PLUGIN_ROOT="/opt/maestro-plugin"\n'
    [[ $# -gt 0 ]] && printf 'MAESTRO_GATE_ALLOW_EXT_SERVICO="%s"\n' "$1"
  } > "$MAESTRO_HOME/gate-policy.sh"
}
proj() { # <nome> [tipo] — projeto com (ou sem) .maestro/project.yaml
  local p="$SB/$1"; mkdir -p "$p/.maestro"
  [[ $# -gt 1 ]] && printf '# maestro — tipo do projeto\nproject_type: %s\n' "$2" > "$p/.maestro/project.yaml"
  printf '%s' "$p"
}
edit() { # <projeto> <caminho relativo> → exit do gate
  printf '{"tool_name":"Write","session_id":"sess-serv","tool_input":{"file_path":"%s/%s"}}' "$1" "$2" \
    | CLAUDE_PROJECT_DIR="$1" bash "$GATE" >/dev/null 2>&1
  echo $?
}

policy "$SERV"
PC=$(proj codigo)            # sem project.yaml: padrão codigo
PK=$(proj codigo2 codigo)    # codigo declarado
PS=$(proj servico servico)

# --- 1. servico: as oito extensões passam sem decision record ----------------
for e in $SERV; do chk "servico: relatorio$e passa sem decisão" "$(edit "$PS" "entrega/relatorio$e")" 0; done
chk "servico: extensão em maiúscula (.XLSX) passa" "$(edit "$PS" "entrega/Plano.XLSX")" 0
chk "servico: código (.py) segue pedindo decisão" "$(edit "$PS" "src/app.py")" 2
chk "servico: .yaml fora da lista segue pedindo decisão" "$(edit "$PS" "conf/x.yaml")" 2

# --- 2. codigo: allowlist de hoje, as mesmas respostas ----------------------
for p in "$PC" "$PK"; do
  t=$([[ "$p" == "$PC" ]] && echo padrão || echo declarado)
  chk "codigo ($t): .md passa" "$(edit "$p" "README.md")" 0
  chk "codigo ($t): .txt passa" "$(edit "$p" "notas.txt")" 0
  chk "codigo ($t): docs/ passa" "$(edit "$p" "docs/x.xlsx")" 0
  for e in .docx .xlsx .csv .pptx .pdf .json; do
    chk "codigo ($t): relatorio$e pede decisão" "$(edit "$p" "entrega/relatorio$e")" 2
  done
done
printf '# x\nproject_type: Servico-x\n' > "$PK/.maestro/project.yaml"
chk "tipo desconhecido vale como codigo" "$(edit "$PK" "a.xlsx")" 2

# --- 3. denylist universal vale também no servico ----------------------------
chk "servico: .claude/settings.json bloqueado" "$(edit "$PS" ".claude/settings.json")" 2
chk "servico: .claude/notas.md bloqueado" "$(edit "$PS" ".claude/notas.md")" 2
chk "servico: .github/workflows/ci.json bloqueado" "$(edit "$PS" ".github/workflows/ci.json")" 2
chk "codigo: .github/workflows/x.md bloqueado" "$(edit "$PC" ".github/workflows/x.md")" 2

# --- 4. política antiga (sem a lista de serviço) degrada para a de código ----
policy
chk "servico com política antiga: .xlsx pede decisão" "$(edit "$PS" "a.xlsx")" 2
chk "servico com política antiga: .md passa" "$(edit "$PS" "a.md")" 0
policy "$SERV"

# --- 5. maestro init grava o tipo em .maestro/project.yaml -------------------
export HOME="$SB/casa"; mkdir -p "$HOME"
for t in servico codigo; do
  P="$SB/init-$t"; mkdir -p "$P"
  (cd "$P" && unset CLAUDE_PROJECT_DIR && "$BIN" init --tipo "$t" --nome "Teste $t" >/dev/null 2>&1)
  chk "init --tipo $t grava project_type: $t" "$(grep -c "^project_type: $t$" "$P/.maestro/project.yaml" 2>/dev/null)" 1
done
chk "projeto do init servico: .xlsx passa" "$(edit "$SB/init-servico" "custos.xlsx")" 0
chk "projeto do init codigo: .xlsx pede decisão" "$(edit "$SB/init-codigo" "custos.xlsx")" 2
cp "$SB/init-codigo/.maestro/project.yaml" "$SB/antes"
(cd "$SB/init-codigo" && unset CLAUDE_PROJECT_DIR && "$BIN" init --tipo servico >/dev/null 2>&1)
cmp -s "$SB/antes" "$SB/init-codigo/.maestro/project.yaml" && ok "init não sobrescreve project.yaml" \
  || bad "init não sobrescreve project.yaml"

# --- 6. NFR: sem Bun, abaixo de 50 ms ----------------------------------------
grep -Eq '(^|[^a-z_])bun([^a-z_]|$)' <(grep -v '^[[:space:]]*#' "$GATE") \
  && bad "pre-tool-gate.sh chama bun" || ok "pre-tool-gate.sh não chama bun"
FX="$SB/serv.json"
printf '{"tool_name":"Write","session_id":"sess-serv","tool_input":{"file_path":"%s/entrega/r.xlsx"}}' "$PS" > "$FX"
export CLAUDE_PROJECT_DIR="$PS"
maestro_latency_read_load
maestro_latency_probe "$GATE"
maestro_latency_measure "$GATE" "$FX"
maestro_latency_report "allowlist-servico" "$MIN" "$MED" "$MAX" 50
case "$MAESTRO_LATENCY_VERDICT" in
  ok) ok "latência ok — servico (mediana ${MED}ms < teto ${MAESTRO_LATENCY_TETO}ms)" ;;
  inconclusivo) echo "INCONCLUSIVO sob carga — servico (mediana ${MED}ms)" ;;
  fail) bad "regressão de latência — servico (mediana ${MED}ms >= teto ${MAESTRO_LATENCY_TETO}ms)" ;;
esac

exit "$fail"
