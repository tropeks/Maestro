#!/usr/bin/env bash
# wish tropeks/Maestro#74 — instalação limpa de ponta a ponta num container Debian, com teto de 30 min.
#
# Fora do container (o modo padrão), o script só cria o container, copia a si mesmo para dentro e
# cronometra. Dentro (--dentro), refaz o caminho do README do zero: instala bash, gawk, jq, flock, git e Bun,
# instala o Claude Code (o README instala o plugin por ele), clona o repo, instala o plugin
# (marketplace de diretório + `claude plugin install`), liga o CLI no PATH, roda `maestro doctor` e leva
# uma ordem de exemplo até o aceite (create → baseline → entrega → evidence → accept).
#
# Rede: só o pull da imagem, o apt, o instalador do Bun e o do Claude Code, e o clone. A sessão do Claude
# (a única que fala com a API) roda só com credencial; sem ela o passo é pulado com AVISO e o resto roda.
# $HOME do host: nada é lido nem montado; o container não recebe volume. Entram só as variáveis abaixo.
#
# Uso:  bash tests/e2e/instalacao-limpa.sh
# Env:  MAESTRO_E2E_REPO   repo a clonar (padrão https://github.com/tropeks/Maestro)
#       MAESTRO_E2E_REF    branch, tag ou sha (padrão main)
#       MAESTRO_E2E_IMAGEM imagem (padrão debian:bookworm-slim)
#       MAESTRO_E2E_TETO_S teto em segundos (padrão 1800)
#       MAESTRO_E2E_DOCKER_ARGS  argumentos extras do `docker create` (ex.: --network host)
#       MAESTRO_E2E_CA     bundle PEM extra, para rede com proxy TLS (copiado para o container)
#       ANTHROPIC_API_KEY | CLAUDE_CODE_OAUTH_TOKEN   credencial do passo do Claude (opcional)
#       http(s)_proxy, no_proxy   repassados quando definidos
# Saída: "== <passo>", "AVISO: ...", "tempo_total_s=<N>"; exit 0 ok · 1 falhou ou passou do teto ·
#        2 ambiente (sem docker).
set -uo pipefail

CRED_VARS=(ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN)
PROXY_VARS=(HTTPS_PROXY HTTP_PROXY NO_PROXY https_proxy http_proxy no_proxy)

falha() { echo "FAIL: $*"; exit 1; }
passo() { echo "== $*"; }

tem_credencial() {
  local v
  for v in "${CRED_VARS[@]}"; do [[ -n "${!v:-}" ]] && return 0; done
  return 1
}

# ------------------------------------------------------------------ dentro do container
instala_deps() {
  # MAESTRO_E2E_DEPS=pula: costura do teste hermético (tests/cli/test-instalacao-limpa.sh),
  # que roda o --dentro na própria máquina, com as dependências já presentes.
  # gawk: o mawk 1.3.4 20200120 do Debian 12 não entende intervalo de regex ({40}) e o
  # evidence lê o recibo como ilegível; o aceite nunca passa (achado deste teste).
  if [[ "${MAESTRO_E2E_DEPS:-}" == pula ]]; then
    echo "   (dependências já presentes: MAESTRO_E2E_DEPS=pula)"
    return 0
  fi
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq || falha "apt-get update"
  apt-get install -y -qq --no-install-recommends \
    bash gawk jq util-linux git ca-certificates curl unzip >/dev/null || falha "apt-get install"
  if [[ -f /e2e-ca.crt ]]; then
    cp /e2e-ca.crt /usr/local/share/ca-certificates/e2e-ca.crt && update-ca-certificates >/dev/null
    export NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt
  fi
  curl -fsSL https://bun.sh/install | bash >/dev/null 2>&1 || falha "instalação do Bun"
  curl -fsSL https://claude.ai/install.sh | bash >/dev/null 2>&1 || falha "instalação do Claude Code"
}

ordem_de_exemplo() { # uma tarefa pequena, do --create ao --accept, num projeto novo
  local P="$1" G=(git -C "$1" -c user.email=e2e@maestro -c user.name=e2e) OF B
  mkdir -p "$P"; "${G[@]}" init -q -b main
  echo '# projeto de exemplo do e2e' > "$P/README.md"
  "${G[@]}" add -A; "${G[@]}" commit -qm base
  printf '## Objetivo\nUma função soma.\n## Critérios de aceite\n- `bash test.sh` sai 0.\n' \
    | maestro order --create --title "Soma de exemplo" --project "$P" --session e2e-exec \
    || falha "order --create"
  OF=$(ls "$P"/.maestro/orders/001-*.md) || falha "ordem 001 não criada"
  # o fim: declarado é o único comando que o evidence aceita gravar (ordem 078)
  awk '/^- fim:/ { print "- fim: `bash test.sh`"; next } { print }' "$OF" > "$OF.tmp" && mv "$OF.tmp" "$OF"
  "${G[@]}" add -A .maestro; "${G[@]}" commit -qm "ordem 001"
  maestro order --baseline 1 --project "$P" >/dev/null || falha "order --baseline"
  B=$(sed -n 's/^branch: //p' "$OF" | head -1)
  "${G[@]}" checkout -qb "$B"
  printf 'soma() { echo $(( $1 + $2 )); }\n' > "$P/soma.sh"
  printf 'source ./soma.sh\n[ "$(soma 2 3)" = 5 ]\n' > "$P/test.sh"
  "${G[@]}" add -A; "${G[@]}" commit -qm entrega
  (cd "$P" && maestro evidence --record --label order-1 --project "$P" -- bash test.sh) \
    || falha "evidence --record"
  maestro order --accept 1 --project "$P" --session e2e-diretor --intent-reviewed \
    || { maestro order --status 1 --project "$P"; falha "order --accept"; }
  grep -q '^accepted_at: ' "$OF" || falha "ordem sem accepted_at depois do aceite"
}

dentro() {
  local CLONE="${MAESTRO_E2E_CLONE:-/opt/maestro}" BIN_DIR="${MAESTRO_E2E_BIN_DIR:-/usr/local/bin}"
  local REPO_URL="${MAESTRO_E2E_REPO:-https://github.com/tropeks/Maestro}" REF="${MAESTRO_E2E_REF:-main}"
  export MAESTRO_NO_UPDATE_CHECK=1 PATH="$HOME/.bun/bin:$HOME/.local/bin:$PATH"

  passo "dependências (bash, gawk, jq, flock, git, Bun, Claude Code)"
  instala_deps
  local d
  for d in bash jq flock git bun claude; do command -v "$d" >/dev/null || falha "$d ausente depois da instalação"; done

  passo "clone de $REPO_URL ($REF)"
  git clone -q "$REPO_URL" "$CLONE" || falha "git clone"
  git -C "$CLONE" -c advice.detachedHead=false checkout -q "$REF" || falha "git checkout $REF"

  passo "plugin (marketplace de diretório + install) e CLI no PATH"
  claude plugin marketplace add "$CLONE" >/dev/null || falha "claude plugin marketplace add"
  claude plugin install maestro@maestro >/dev/null || falha "claude plugin install"
  mkdir -p "$BIN_DIR" && ln -sf "$CLONE/bin/maestro" "$BIN_DIR/maestro"
  export PATH="$BIN_DIR:$PATH"

  passo "maestro doctor"
  maestro doctor --ci || falha "maestro doctor saiu $?"

  passo "ordem de exemplo até o aceite"
  ordem_de_exemplo "$(mktemp -d)/exemplo"

  passo "sessão do Claude com o plugin ativo"
  if tem_credencial; then
    bash "$CLONE/tests/e2e/test-live-dispatch.sh"; local rc=$?
    [[ $rc -eq 1 ]] && falha "sessão do Claude desobedeceu aos trilhos"
    [[ $rc -eq 2 ]] && echo "AVISO: sessão do Claude inconclusiva (ver linha acima)"
  else
    echo "AVISO: sem credencial do Claude (${CRED_VARS[*]}): passo pulado, o resto rodou"
  fi
  echo "ok: instalação limpa de ponta a ponta"
}

# ------------------------------------------------------------------ fora do container
fora() {
  command -v docker >/dev/null || { echo "INCONCLUSIVE: docker ausente do PATH"; exit 2; }
  local IMAGEM="${MAESTRO_E2E_IMAGEM:-debian:bookworm-slim}" TETO="${MAESTRO_E2E_TETO_S:-1800}"
  local SELF; SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

  local args=(create) v
  for v in MAESTRO_E2E_REPO MAESTRO_E2E_REF "${PROXY_VARS[@]}" "${CRED_VARS[@]}"; do
    [[ -n "${!v:-}" ]] && args+=(-e "$v")
  done
  # shellcheck disable=SC2206 # argumentos extras são palavras, de propósito
  [[ -n "${MAESTRO_E2E_DOCKER_ARGS:-}" ]] && args+=(${MAESTRO_E2E_DOCKER_ARGS})
  args+=("$IMAGEM" bash /instalacao-limpa.sh --dentro)

  local inicio rc=0 cid
  inicio=$(date +%s)
  cid=$(docker "${args[@]}") || { echo "FAIL: docker create"; exit 1; }
  docker cp "$SELF" "$cid:/instalacao-limpa.sh" >/dev/null || rc=1
  if [[ $rc -eq 0 && -n "${MAESTRO_E2E_CA:-}" ]]; then
    docker cp "$MAESTRO_E2E_CA" "$cid:/e2e-ca.crt" >/dev/null || rc=1
  fi
  [[ $rc -eq 0 ]] && { docker start -a "$cid" || rc=1; }
  docker rm -f "$cid" >/dev/null 2>&1
  local total=$(( $(date +%s) - inicio ))
  echo "tempo_total_s=$total"
  [[ $rc -eq 0 ]] || { echo "FAIL: instalação limpa falhou dentro do container"; exit 1; }
  (( total > TETO )) && { echo "FAIL: passou do teto (${total}s > ${TETO}s)"; exit 1; }
  echo "PASS: instalação limpa em ${total}s (teto ${TETO}s)"
}

if [[ "${1:-}" == --dentro ]]; then dentro; else fora; fi
