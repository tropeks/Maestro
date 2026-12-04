#!/usr/bin/env bash
# wish Maestro#77 — gate do projeto de serviço. O tipo é gravado pelo
# `maestro init`; a política é compilada pelo session-start, como numa sessão.
source "$(dirname "${BASH_SOURCE[0]}")/comum.sh"
export HOME="$SB/casa"; mkdir -p "$HOME"
S=$(projeto servico); C=$(projeto codigo)
no_projeto "$S" "$M" init --tipo servico --nome Servico >/dev/null 2>&1
no_projeto "$C" "$M" init --tipo codigo --nome Codigo >/dev/null 2>&1

sessao() { # <proj>
  printf '{"session_id":"s77","cwd":"%s","source":"startup"}' "$1" \
    | no_projeto "$1" bash "$ARV/hooks/session-start.sh" >/dev/null 2>&1
}
edita() { # <proj> <caminho> <rc esperado>
  local rc=0
  printf '{"tool_name":"Write","session_id":"s77-sem-decisao","tool_input":{"file_path":"%s/%s"}}' "$1" "$2" \
    | no_projeto "$1" bash "$ARV/hooks/pre-tool-gate.sh" >/dev/null 2>&1 || rc=$?
  [[ $rc -eq $3 ]]
}

sessao "$S"
for e in docx xlsx csv pptx pdf json md txt; do
  confere "servico: .$e passa sem decisão" edita "$S" "entrega/r.$e" 0
done
confere "servico: .py segue pedindo decisão" edita "$S" "app/x.py" 2
confere "servico: .claude/ barrado" edita "$S" ".claude/notas.md" 2
confere "servico: .github/workflows/ barrado" edita "$S" ".github/workflows/x.json" 2
sessao "$C"
confere "codigo: .md passa" edita "$C" "r.md" 0
for e in docx xlsx csv pptx pdf json; do
  confere "codigo: .$e pede decisão" edita "$C" "entrega/r.$e" 2
done
confere "o gate não chama bun" sem "$(grep -v '^[[:space:]]*#' "$ARV/hooks/pre-tool-gate.sh")" '(^|[^a-z_])bun([^a-z_]|$)'
fim
