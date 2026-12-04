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

# p0_arquivo <arvore> <area> <rel> — um arquivo de teste, com HOME e TMPDIR só dele.
p0_arquivo() {
  mkdir -p "$2/home" "$2/mhome" "$2/tmp"
  p0_isolado "$1" "$2" "${P0_SEGUNDOS_TESTE:-600}" bash "$1/$3"
}

# p0_arquivos <arvore> <area> <log> <rel...> — nomes dos que falham, um por linha.
# Roda P0_PARALELO de cada vez; o que falhar é repetido sozinho e só conta se
# falhar de novo (contenção de máquina não vira regressão).
p0_arquivos() {
  local arv="$1" area="$2" log="$3" i
  shift 3
  local -a rels=("$@")
  mkdir -p "$area"
  : > "$log"
  for i in "${!rels[@]}"; do
    ( p0_arquivo "$arv" "$area/p$i" "${rels[i]}" > "$area/p$i.log" 2>&1 || : > "$area/p$i.falhou" ) &
    while (( $(jobs -rp | wc -l) >= ${P0_PARALELO:-6} )); do wait -n; done
  done
  wait
  for i in "${!rels[@]}"; do
    printf '== %s\n' "${rels[i]}" >> "$log"
    cat "$area/p$i.log" >> "$log"
    [[ -e "$area/p$i.falhou" ]] || continue
    printf '== %s (repetido sozinho)\n' "${rels[i]}" >> "$log"
    p0_arquivo "$arv" "$area/s$i" "${rels[i]}" >> "$log" 2>&1 || printf '%s\n' "${rels[i]}"
  done
}

# p0_suite <arvore> <area> <log> — a suíte inteira e o doctor.
p0_suite() {
  local arv="$1" area="$2" log="$3" t
  local -a rels=()
  for t in "$arv"/tests/hooks/test-*.sh "$arv"/tests/lib/test-*.sh "$arv"/tests/cli/test-*.sh; do
    [[ -e "$t" ]] && rels+=("${t#"$arv"/}")
  done
  p0_arquivos "$arv" "$area" "$log" "${rels[@]}"
  if [[ -x "$arv/bin/maestro" ]]; then
    mkdir -p "$area/home" "$area/mhome" "$area/tmp"
    printf '== doctor\n' >> "$log"
    p0_isolado "$arv" "$area" 300 "$arv/bin/maestro" doctor >> "$log" 2>&1 || printf 'doctor\n'
  fi
}

# p0_regressao <base> <entregue> <cópia> <area> <log> <falhas-agora> — falhas dos
# testes DA BASE contra o código entregue. Só repete o que o executor mudou: teste
# intacto já rodou na árvore entregue. Apoio ou fixture mudado = suíte inteira.
p0_regressao() {
  local base="$1" wt="$2" copia="$3" area="$4" log="$5" agora="$6" f rel inteira=0
  local -a mudados=()
  if [[ -d "$base/tests" ]]; then
    while IFS= read -r -d '' f; do
      rel="${f#"$base"/}"
      cmp -s "$f" "$wt/$rel" && continue
      mudados+=("$rel")
      [[ "$rel" =~ ^tests/(hooks|lib|cli)/test-[^/]*\.sh$ ]] || inteira=1
    done < <(find "$base/tests" -type f -print0)
  fi
  if (( inteira )); then
    rm -rf "$copia/tests"; cp -a "$base/tests" "$copia/tests"
    p0_suite "$copia" "$area" "$log"
    return
  fi
  while IFS= read -r rel; do
    [[ "$rel" == doctor ]] || [[ -f "$base/$rel" ]] || continue
    printf '%s\n' "${mudados[@]}" | grep -qxF -- "$rel" || printf '%s\n' "$rel"
  done < "$agora"
  (( ${#mudados[@]} )) || return 0
  for rel in "${mudados[@]}"; do
    mkdir -p "$copia/${rel%/*}"; cp -a "$base/$rel" "$copia/$rel"
  done
  p0_arquivos "$copia" "$area" "$log" "${mudados[@]}"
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
