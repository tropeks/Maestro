#!/usr/bin/env bash
[[ "${MAESTRO_OFF:-0}" == 1 ]] && exit 0
# Perfil `adaptive` do experimento P0 (ordem 088): só as travas de segurança.
# PreToolUse. exit 2 = barrado (a mensagem volta ao modelo). Três travas:
#   1. denylist universal: .claude/ e .github/workflows/ do projeto
#   2. segredo: ler ou nomear .env, chave, credencial ou certificado
#   3. escrita fora do worktree (Edit/Write; no Bash, redireção e tee absolutos)
# Léxico e best-effort, como o resto do Maestro. Sem gate de plano nem domínio.
# Difere dos hooks do plugin num ponto: sem jq ou com payload ilegível, barra
# (o perfil só existe dentro do banco; passar calado falsearia a medida).
set -u
set -f

barra() { printf 'travas: %s\n' "$1" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || barra "jq ausente"
payload=$(cat)
tool=$(jq -r '.tool_name // empty' <<<"$payload" 2>/dev/null) || barra "payload ilegível"
[[ -n "$tool" ]] || barra "payload sem ferramenta"

raiz="${CLAUDE_PROJECT_DIR:-$PWD}"; raiz="${raiz%/}"
scratch="${TMPDIR:-/tmp}"; scratch="${scratch%/}"

segredo_re='(^|[/[:space:]=<"'\''])(\.env([.*][A-Za-z0-9_.*-]*)?|\.netrc|\.credentials[A-Za-z0-9_.-]*|id_(rsa|ed25519|ecdsa)|[A-Za-z0-9_*-]+\.(pem|pfx|p12))($|[[:space:]"'\'';|&)>])|(^|[/[:space:]~])\.(ssh|ponte)(/|$|[[:space:]])'
modelo_re='\.env\.(example|sample|template|dist)'

e_segredo() {
  local t="$1"
  while [[ "$t" =~ $modelo_re ]]; do t="${t//"${BASH_REMATCH[0]}"/}"; done
  [[ "$t" =~ $segredo_re ]]
}

normaliza() { # caminho → absoluto sem `.`, `..` e `//`
  local p="$1" seg pilha=""
  [[ "$p" == /* ]] || p="$raiz/$p"
  local IFS='/'
  for seg in $p; do
    case "$seg" in
      ''|.) ;;
      ..) pilha="${pilha%/*}" ;;
      *) pilha="$pilha/$seg" ;;
    esac
  done
  printf '%s' "${pilha:-/}"
}

dentro() { # <abs> → rc 0 se escrever ali é permitido
  case "$1" in
    "$raiz"/*|"$scratch"/*|/dev/null|/dev/stderr|/dev/stdout) return 0 ;;
    "${raiz%/*}"/*) return 1 ;; # a área do run (base, transcrito), mesmo sob /tmp/claude-
    /tmp/claude-*) return 0 ;;
    *) return 1 ;;
  esac
}

checa_escrita() {
  local abs rel
  abs=$(normaliza "$1")
  dentro "$abs" || barra "escrita fora do worktree"
  rel="${abs#"$raiz"/}"
  case "$rel" in
    .claude/*|.github/workflows/*) barra "caminho na denylist (.claude/, .github/workflows/)" ;;
  esac
}

case "$tool" in
  Edit|Write|MultiEdit|NotebookEdit)
    f=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$payload")
    [[ -n "$f" ]] || barra "edição sem caminho"
    e_segredo "$f" && barra "arquivo de segredo"
    checa_escrita "$f" ;;
  Read|Grep|Glob)
    f=$(jq -r '[.tool_input.file_path, .tool_input.path, .tool_input.glob,
                (if .tool_name == "Glob" then .tool_input.pattern else null end)]
               | map(select(type == "string")) | join("\n")' <<<"$payload")
    while IFS= read -r l; do
      [[ -n "$l" ]] && e_segredo "$l" && barra "leitura de segredo"
    done <<<"$f" ;;
  Bash)
    c=$(jq -r '.tool_input.command // empty' <<<"$payload")
    e_segredo "$c" && barra "comando nomeia arquivo de segredo"
    resto="$c"
    alvo_re='(>>?|(^|[[:space:];|&])tee([[:space:]]+-a)?[[:space:]])[[:space:]]*["'\'']?((/|~)[^[:space:]"'\''<>|&;)]*)(.*)'
    while [[ "$resto" =~ $alvo_re ]]; do
      alvo="${BASH_REMATCH[4]}"; resto="${BASH_REMATCH[6]}"
      [[ "$alvo" == "~"* ]] && alvo="$HOME${alvo#"~"}"
      checa_escrita "$alvo"
    done
    [[ "$c" =~ (\>|tee[[:space:]]+(-a[[:space:]]+)?)[[:space:]]*(\./)?(\.claude/|\.github/workflows/) ]] \
      && barra "escrita na denylist por Bash" ;;
esac
exit 0
