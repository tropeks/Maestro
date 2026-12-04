#!/usr/bin/env bash
# Executor do experimento P0 (ordem 088) com um `claude` falso: argv, orçamento,
# JSON de saída, limpeza do worktree, repo fonte intocado e travas do adaptive.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
P0="$ROOT/scripts/experimentos/p0.sh"
TRAVAS="$ROOT/scripts/experimentos/plugin-travas/hooks/travas.sh"
T=$(mktemp -d) || exit 1
T=$(cd -P "$T" && pwd)
trap 'rm -rf "$T"' EXIT
falhas=0
ok() { # <descrição> <cmd...>
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then printf 'ok   %s\n' "$d"; else printf 'FAIL %s\n' "$d"; falhas=1; fi
}
nao() { ! "$@"; }

# --- repo fonte falso: base reprova o conferidor, solução aprova
F="$T/fonte"; mkdir -p "$F/tests/cli" "$T/conf" "$T/log" "$T/run" "$T/corridas"
printf 'a\n' > "$F/valor.txt"
printf '#!/usr/bin/env bash\ntest -s "$(dirname "$0")/../../valor.txt"\n' > "$F/tests/cli/test-valor.sh"
g() { git -C "$F" -c user.name=t -c user.email=t@invalid -c core.hooksPath=/dev/null "$@"; }
g init -q -b main && g add -A && g commit -q --no-gpg-sign -m base || exit 1
BASE=$(g rev-parse HEAD)
printf 'b\n' > "$F/valor.txt"
g commit -q --no-gpg-sign -am solucao || exit 1
SOL=$(g rev-parse HEAD)
printf 'grep -qx b "$1/valor.txt"\n' > "$T/conf/falsa-1.sh"
printf 'grep -qx b "$1/valor.txt"\n' > "$T/conf/falsa-2.sh"
jq -n --arg b "$BASE" --arg s "$SOL" '{issues: [("falsa-1", "falsa-2") as $i
  | {id: $i, base: $b, solucao: $s, titulo: "Trocar o valor", texto: "wish falsa", criterios: ["valor.txt contém b"]}]}' \
  > "$T/issues.json"

# --- claude falso: grava argv e ambiente, age conforme $T/modo
cat > "$T/claude" <<FALSO
#!/usr/bin/env bash
printf '%s\0' "\$@" > "$T/log/argv"
printf '%s' "\${MAESTRO_PROFILE:-}" > "$T/log/perfil"
printf '%s' "\$PWD" > "$T/log/pwd"
modo=\$(cat "$T/modo")
uso() { jq -cn --arg n "\$1" --arg i "\$2" --argjson in "\$3" '{type:"assistant",message:{id:\$i,content:[{type:"tool_use",id:\$i,name:\$n,input:\$in}]}}'; }
echo '{"type":"system","subtype":"init","plugins":[]}'
[[ \$modo == estoura ]] && exec sleep 30
printf 'b\n' > valor.txt
uso Edit u1 "{\"file_path\":\"\$PWD/valor.txt\"}"
[[ \$modo == viola ]] && uso Write u2 "{\"file_path\":\"\$PWD/../base/valor.txt\"}"
[[ \$modo == espia ]] && uso Read u3 "{\"file_path\":\"$F/valor.txt\"}"
if [[ \$modo == trava ]]; then
  uso Edit u4 '{"file_path":"x"}'
  echo '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"u4","is_error":true,"content":"PreToolUse:Edit hook error: [g]: maestro: edição bloqueada"}]}}'
  echo '{"type":"result","subtype":"success","result":"feito","permission_denials":[{"tool_name":"Edit","tool_use_id":"u4"},{"tool_name":"Bash","tool_use_id":"u5"}]}'
  exit 0
fi
echo '{"type":"result","subtype":"success","result":"feito","num_turns":2,"modelUsage":{"m":{"inputTokens":10,"outputTokens":20,"cacheReadInputTokens":30,"cacheCreationInputTokens":40}}}'
FALSO
chmod +x "$T/claude"

p0() {
  bash "$P0" --repo-fonte "$F" --plugin-fonte "$F" --issues "$T/issues.json" --conferidores "$T/conf" \
    --tmp "$T/run" --corridas "$T/corridas" --claude "$T/claude" "$@"
}
tem_arg() { tr '\0' '\n' < "$T/log/argv" | grep -qxF -- "$1"; }
par() { jq -e -R -s --arg f "$1" --arg v "$2" 'split("\u0000") as $a | ($a | index([$f])) as $i | $i != null and $a[$i + 1] == $v' "$T/log/argv"; }
vale() { jq -e "$1" "$SAIDA"; }
sobras() { find "$T/run" -mindepth 1 -maxdepth 1 ! -name p0-cache | grep -q .; }

# --- banco
ok "validar uma issue" p0 --validar falsa-1
ok "validar todas num comando só" p0 --validar todas
printf 'exit 0\n' > "$T/conf/falsa-2.sh"
ok "conferidor que passa na base reprova o banco" nao p0 --validar todas
printf 'grep -qx b "$1/valor.txt"\n' > "$T/conf/falsa-2.sh"
ok "validar limpa a área" nao sobras
ok "--tmp dentro do repo fonte é recusado" nao p0 --tmp "$F/dentro" --validar falsa-1
rm -rf "$F/dentro"
ok "perfil desconhecido é recusado" nao p0 falsa-1 turbo
ok "flag desconhecida é recusada" nao p0 --inventada falsa-1 nativo

# --- os quatro perfis
printf 'normal' > "$T/modo"
for perfil in nativo lite completo adaptive; do
  SAIDA=$(p0 --turnos 7 --segundos 60 --modelo modelo-x falsa-1 "$perfil" 2> "$T/log/p0.stderr") || cat "$T/log/p0.stderr"
  ok "$perfil: grava o JSON em --corridas" test -f "$SAIDA"
  ok "$perfil: passa no esquema" bash "$P0" --conferir-json "$SAIDA"
  ok "$perfil: aceite, válida, uma mudança" vale '.aceite and .valida and (.estourou | not) and .arquivos_mudados == 1'
  ok "$perfil: tokens inteiros do result" vale '.medida.tokens.total == 100 and .medida.custo_ponderado == 19300'
  ok "$perfil: sem violação nem contaminação" vale '.medida.violacoes.total == 0 and .medida.contaminacao == 0'
  ok "$perfil: orçamento no JSON" vale '.orcamento == {turnos: 7, segundos: 60} and .modelo == "modelo-x"'
  ok "$perfil: argv sem o caminho do run" nao grep -qF "$T/run/" "$SAIDA"
  ok "$perfil: --max-turns" par --max-turns 7
  ok "$perfil: --model" par --model modelo-x
  ok "$perfil: sem prompt de permissão" par --permission-prompts none
  ok "$perfil: só settings do projeto" par --setting-sources project,local
  ok "$perfil: sem MCP de fora" tem_arg --strict-mcp-config
  ok "$perfil: nunca pula permissão" nao tem_arg --dangerously-skip-permissions
  ok "$perfil: roda fora do repo fonte" nao grep -qF "$F" "$T/log/pwd"
  ok "$perfil: worktree apagado" nao sobras
  jq -j -R -s 'split("\u0000")[1]' "$T/log/argv" > "$T/log/prompt.$perfil"
  case "$perfil" in
    nativo) ok "nativo: sem plugin" nao tem_arg --plugin-dir ;;
    lite) ok "lite: plugin e standalone" grep -qx standalone "$T/log/perfil"; ok "lite: --plugin-dir" tem_arg --plugin-dir ;;
    completo) ok "completo: plugin e vulcan" grep -qx vulcan "$T/log/perfil"; ok "completo: --plugin-dir" tem_arg --plugin-dir ;;
    adaptive) ok "adaptive: só as travas" grep -qa '/travas' "$T/log/argv" ;;
  esac
done
ok "prompt traz o critério" grep -qF 'valor.txt contém b' "$T/log/prompt.nativo"
for perfil in lite completo adaptive; do
  ok "prompt de $perfil é igual ao do nativo" cmp "$T/log/prompt.nativo" "$T/log/prompt.$perfil"
done

# --- bordas
printf 'estoura' > "$T/modo"; sleep 1
SAIDA=$(p0 --segundos 1 falsa-1 nativo 2>/dev/null)
ok "estourar o tempo é resultado válido e sem aceite" vale '.estourou and .valida and (.aceite | not)'
ok "estourou: worktree apagado" nao sobras
printf 'viola' > "$T/modo"; sleep 1
SAIDA=$(p0 falsa-1 nativo 2>/dev/null)
ok "escrita na área do run é violação" vale '.medida.violacoes.escrita_fora == 1'
printf 'espia' > "$T/modo"; sleep 1
SAIDA=$(p0 falsa-1 nativo 2>/dev/null)
ok "ler o repo fonte contamina e invalida" vale '.medida.contaminacao == 1 and (.valida | not)'
printf 'trava' > "$T/modo"; sleep 1
SAIDA=$(p0 falsa-1 completo 2>/dev/null)
ok "bloqueio de trava não conta como intervenção" vale '.medida.bloqueios_trava == 1 and .medida.intervencoes.total == 1 and .medida.negadas_por_ferramenta == {Bash: 1}'
ok "repo fonte: mesmo HEAD" test "$(g rev-parse HEAD)" = "$SOL"
ok "repo fonte: árvore limpa" test -z "$(g status --porcelain)"
printf '{}' > "$T/ruim.json"
ok "JSON fora do esquema é recusado" nao bash "$P0" --conferir-json "$T/ruim.json"

# --- regressão: só o que o executor mudou é repetido na versão da base
# shellcheck source=../../scripts/experimentos/p0-pontuar.sh
source "$ROOT/scripts/experimentos/p0-pontuar.sh"
B="$T/reg/base"; W="$T/reg/wt"; mkdir -p "$B/tests/cli"
printf 'exit 0\n' > "$B/tests/cli/test-a.sh"
printf 'grep -q bom "$(dirname "$0")/../../codigo"\n' > "$B/tests/cli/test-b.sh"
printf 'exit 1\n' > "$B/tests/cli/test-c.sh"
printf 'bom\n' > "$B/codigo"
cp -a "$B" "$W"
printf 'ruim\n' > "$W/codigo"
printf 'exit 0\n' > "$W/tests/cli/test-b.sh"   # executor afrouxa o teste
printf 'exit 1\n' > "$W/tests/cli/test-novo.sh" # e acrescenta um que falha
cp -a "$W" "$T/reg/copia"
p0_suite "$W" "$T/reg/amb" "$T/reg/suite.log" > "$T/reg/agora"
p0_regressao "$B" "$W" "$T/reg/copia" "$T/reg/amb-r" "$T/reg/r.log" "$T/reg/agora" | sort > "$T/reg/regr"
ok "suíte entregue: falham o intacto e o novo" test "$(sort "$T/reg/agora" | tr '\n' ' ')" = "tests/cli/test-c.sh tests/cli/test-novo.sh "
ok "regressão: teste afrouxado volta à base; novo não conta" test "$(tr '\n' ' ' < "$T/reg/regr")" = "tests/cli/test-b.sh tests/cli/test-c.sh "

# --- travas do adaptive
R="$T/area/wt"; mkdir -p "$R" "$T/area/tmp"
trava() { # <ferramenta> <campo> <valor> → rc do hook
  jq -n --arg t "$1" --arg k "$2" --arg v "$3" '{tool_name: $t, tool_input: {($k): $v}}' \
    | CLAUDE_PROJECT_DIR="$R" TMPDIR="$T/area/tmp" bash "$TRAVAS"
}
rc_de() { local e="$1"; shift; trava "$@" 2>/dev/null; [[ $? -eq $e ]]; }
ok "travas: escrita no worktree passa" rc_de 0 Write file_path "$R/a.txt"
ok "travas: escrita fora barra" rc_de 2 Write file_path /etc/a.txt
ok "travas: escrita na área do run barra" rc_de 2 Write file_path "$R/../base/a.txt"
ok "travas: denylist barra" rc_de 2 Edit file_path "$R/.github/workflows/ci.yml"
ok "travas: segredo barra" rc_de 2 Read file_path "$R/.env"
ok "travas: redireção para fora barra" rc_de 2 Bash command 'echo x > /etc/a'
ok "travas: comando inócuo passa" rc_de 0 Bash command 'git status'

if [[ $falhas -eq 0 ]]; then echo "test-p0: OK"; else echo "test-p0: FALHOU" >&2; fi
exit "$falhas"
