# shellcheck shell=bash
# scripts/experimentos/p0-pontuar.sh — a verificação por fora do P0 (ordem 088):
# extrair árvore limpa, rodar a suíte arquivo a arquivo, o conferidor da issue.
# Sourced por p0.sh. Nada aqui é rodado pelo executor.

# p0_limpo <cmd...> — roda sem as variáveis de fábrica e de sessão do chamador.
p0_limpo() {
  local -a u=()
  local v
  while IFS= read -r v; do
    case "$v" in
      CLAUDE_CONFIG_DIR|CLAUDE_CODE_OAUTH*|CLAUDE_CODE_USE_*) ;;
      MAESTRO_*|PONTE_*|SPOCK_*|HERDR_*|CLAUDE*) u+=(-u "$v") ;;
    esac
  done < <(compgen -e)
  env "${u[@]}" "$@"
}

# p0_extrair <repo-fonte> <sha> <destino> — árvore da base num repo novo, de um
# commit só e sem remoto. Só LÊ o repo fonte.
p0_extrair() {
  mkdir -p "$3" || return 1
  git -C "$1" archive "$2" | tar -x -C "$3" || return 1
  git -C "$3" init -q -b p0 || return 1
  git -C "$3" add -A -f || return 1
  git -C "$3" -c user.name=p0 -c user.email=p0@invalid -c core.hooksPath=/dev/null \
    commit -q --no-gpg-sign -m "base do experimento" || return 1
}

# p0_suite <arvore> <area> <log> — nomes dos arquivos de teste que falham, um por linha.
p0_suite() {
  local arv="$1" area="$2" log="$3" t rel
  mkdir -p "$area/home" "$area/mhome" "$area/tmp"
  : > "$log"
  for t in "$arv"/tests/hooks/test-*.sh "$arv"/tests/lib/test-*.sh "$arv"/tests/cli/test-*.sh; do
    [[ -e "$t" ]] || continue
    rel="${t#"$arv"/}"
    printf '== %s\n' "$rel" >> "$log"
    p0_isolado "$arv" "$area" "${P0_SEGUNDOS_TESTE:-600}" bash "$t" >> "$log" 2>&1 || printf '%s\n' "$rel"
  done
  if [[ -x "$arv/bin/maestro" ]]; then
    printf '== doctor\n' >> "$log"
    p0_isolado "$arv" "$area" 300 "$arv/bin/maestro" doctor >> "$log" 2>&1 || printf 'doctor\n'
  fi
}

# p0_isolado <dir> <area> <segundos> <cmd...> — HOME, MAESTRO_HOME e TMPDIR da área.
p0_isolado() {
  local dir="$1" area="$2" seg="$3"; shift 3
  (cd "$dir" && p0_limpo HOME="$area/home" MAESTRO_HOME="$area/mhome" TMPDIR="$area/tmp" \
    MAESTRO_NO_UPDATE_CHECK=1 timeout --kill-after=10 "$seg" "$@" < /dev/null)
}

# p0_conferir <conferidor> <arvore> <area> <log> — rc do conferidor da issue.
p0_conferir() {
  mkdir -p "$3/home" "$3/mhome" "$3/tmp"
  p0_isolado "$2" "$3" "${P0_SEGUNDOS_CONFERIDOR:-300}" bash "$1" "$2" > "$4" 2>&1
}

# p0_menos <arquivo-a> <arquivo-b> — linhas de a que não estão em b.
p0_menos() {
  grep -vxF -f "$2" "$1" || true
}

p0_lista_json() { jq -R -s 'split("\n") | map(select(length > 0))' "$1"; }
