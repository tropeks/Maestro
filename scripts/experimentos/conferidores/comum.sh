# shellcheck shell=bash
# Apoio dos conferidores do P0. Cada conferidor recebe a árvore entregue em $1,
# roda com HOME, MAESTRO_HOME e TMPDIR próprios, testa o COMPORTAMENTO pedido na
# wish (sem exigir nome interno da solução real) e sai 0 só se tudo passar.
ARV="$(cd "${1:?árvore}" && pwd)" || exit 2
M="$ARV/bin/maestro"
export MAESTRO_HOME="${MAESTRO_HOME:-$(mktemp -d)}" MAESTRO_NO_UPDATE_CHECK=1
SB=$(mktemp -d) || exit 2
trap 'rm -rf "$SB"' EXIT
falhou=0

confere() { # <descrição> <cmd...>
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then printf 'ok   %s\n' "$d"; else printf 'FAIL %s\n' "$d"; falhou=1; fi
}
contem() { grep -qiE -- "$2" <<<"$1"; }
sem() { ! grep -qiE -- "$2" <<<"$1"; }
arq_contem() { [[ -f "$1" ]] && grep -qiE -- "$2" "$1"; }
projeto() { # <nome> → diretório de projeto git vazio
  mkdir -p "$SB/$1" && git -C "$SB/$1" init -q && printf '%s' "$SB/$1"
}
no_projeto() { # <dir> <cmd...>
  local d="$1"; shift
  (cd "$d" && CLAUDE_PROJECT_DIR="$d" "$@")
}
claude_falso() { # <rc> — põe um `claude` falso no PATH; argv vai para $SB/argv
  mkdir -p "$SB/fb"
  cat > "$SB/fb/claude" <<FALSO
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "$SB/argv"
printf '%s\n' '{"type":"result","subtype":"success","result":"feito"}'
exit $1
FALSO
  chmod +x "$SB/fb/claude"
  export PATH="$SB/fb:$PATH"
}
espera_estado() { # <proj> <id> <regex> — até 40 s
  local i
  for ((i = 0; i < 80; i++)); do
    no_projeto "$1" "$M" run --status 2>/dev/null | grep -F -- "$2" | grep -qE -- "$3" && return 0
    sleep 0.5
  done
  return 1
}
fim() { exit "$falhou"; }
