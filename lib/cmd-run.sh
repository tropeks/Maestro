#!/usr/bin/env bash
# maestro lib/cmd-run.sh — `maestro run`: gerente headless, uma tarefa por run
# (INTENT v7, Resultado "Tarefa roda num gerente headless com contexto limpo";
# wish tropeks/Maestro#81).
#
# A conversa principal só despacha (`maestro run <tarefa>` volta na hora com o
# id) e lê o relatório (até 20 linhas). O transcrito do `claude -p` fica em
# .maestro/runs/<id>/transcrito.jsonl e nunca volta pela saída deste comando.
#
# Estado por run, em arquivos (bash puro, sem Bun): tarefa, estado
# (fila|rodando|ok|falhou|estourou), pid (supervisor), motivo, relatorio.md.
# Tetos: simultâneos (padrão 2), turnos (--max-turns, padrão 40) e tempo
# (padrão 1800 s); env MAESTRO_RUN_{TETO,TURNOS,SEGUNDOS} ou .maestro/run.conf
# (teto=, turnos=, segundos=). O run NUNCA passa --dangerously-skip-permissions:
# usa a lista permissions.allow do .claude/settings.json do projeto.
#
# Costura de teste: MAESTRO_CLAUDE_BIN (padrão `claude`), MAESTRO_RUN_POLL.
#
# Contexto do run (INTENT v7, Resultado "O run carrega só a instrução que a
# tarefa nomeia, com teto de tokens"; wish tropeks/Maestro#82): a tarefa nomeia
# as instruções numa linha `instrucoes: [a.md, b.md]`; o brief leva a tarefa,
# só essas instruções (de .maestro/instrucoes/) e o resumo do INTENT (versão +
# primeiro item de cada seção). Teto do contexto inicial: padrão 8000 tokens
# (env MAESTRO_RUN_TOKENS ou `tokens=` no run.conf), contado como
# tokens = (bytes + 3) / 4, inteiro; acima, recusa ANTES de criar o run, nunca
# trunca. `--dry-run` mostra arquivo, bytes e tokens sem lançar nada.
# `--sem-claude-usuario` (ou MAESTRO_RUN_SEM_USUARIO=1) passa
# `--setting-sources project,local`: o run não herda ~/.claude (docs/PRIMEIROS-PASSOS.md).
#
# Despacho pela conversa principal (wish tropeks/Maestro#83): `/tarefa` chama
# `maestro run --tarefa <nome> --fluxo <f> --pronto <critério> [--instrucoes a.md,b.md]
# -- <descrição>`, que escreve .maestro/tarefas/<nome>.md e lança o run. O aviso de
# fim é do hook UserPromptSubmit (uma linha, bash puro). `--despacho` diz ligado ou
# desligado: MAESTRO_OFF=1, MAESTRO_DESPACHO=0 ou `despacho=0` no run.conf desligam.

_run_proj() { # diretório do projeto: raiz git do cwd, senão o cwd
  git rev-parse --show-toplevel 2>/dev/null || pwd
}

_run_conf() { # <proj> <chave> <env> <padrão> — env vence o arquivo, que vence o padrão
  local v="${!3:-}"
  if [[ -z "$v" && -f "$1/.maestro/run.conf" ]]; then
    v=$(sed -n "s/^$2=\([0-9][0-9]*\)\$/\1/p" "$1/.maestro/run.conf" | tail -n1)
  fi
  [[ "$v" =~ ^[0-9]+$ && "$v" -gt 0 ]] || v="$4"
  printf '%s\n' "$v"
}

_run_set() { # <dir> <arquivo> <valor> — escrita atômica (tmp + mv)
  printf '%s\n' "$3" > "$1/$2.tmp.$$" && mv -f "$1/$2.tmp.$$" "$1/$2"
}

_run_lock() { # <raiz> — trava por mkdir (portátil, sem flock); quebra trava velha
  local n=0
  until mkdir "$1/.trava" 2>/dev/null; do
    n=$((n + 1)); [[ $n -gt 100 ]] && { rm -rf "$1/.trava"; n=0; }
    sleep 0.1
  done
}
_run_unlock() { rmdir "$1/.trava" 2>/dev/null || true; }

_run_vivo() { # <dir> — supervisor do run ainda vivo?
  local pid
  pid=$(cat "$1/pid" 2>/dev/null) || return 1
  [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null
}

_run_vaga() { # <raiz> <dir> <teto> — sob trava: sai 0 se este run pegou a vaga
  local raiz="$1" meu="$2" teto="$3" d rodando=0 primeiro=""
  for d in "$raiz"/*/; do
    d="${d%/}"; [[ -f "$d/estado" ]] || continue
    case "$(cat "$d/estado")" in
      rodando)
        if _run_vivo "$d"; then rodando=$((rodando + 1))
        else _run_set "$d" motivo "supervisor sumiu"; _run_set "$d" estado falhou; fi ;;
      fila) [[ -z "$primeiro" ]] && primeiro="$d" ;;
    esac
  done
  [[ "$primeiro" == "$meu" && $rodando -lt $teto ]] || return 1
  _run_set "$meu" pid "$$"
  _run_set "$meu" estado rodando
}

_run_relatorio() { # <dir> <id> <estado> <motivo> — até 20 linhas, nunca o transcrito
  local dir="$1" corpo=""
  if [[ -s "$dir/resumo.md" ]]; then
    corpo=$(head -n 16 "$dir/resumo.md")
  elif command -v jq >/dev/null 2>&1; then
    corpo=$(grep '"type":"result"' "$dir/transcrito.jsonl" 2>/dev/null | tail -n1 \
      | jq -r '.result // empty' 2>/dev/null | head -n 16) || true
  fi
  {
    printf '# run %s · %s\n' "$2" "$3"
    [[ -n "$4" ]] && printf 'motivo: %s\n' "$4"
    printf 'transcrito: .maestro/runs/%s/transcrito.jsonl\n' "$2"
    printf '%s\n' "${corpo:-(o run não deixou resumo)}"
  } | head -n 20 > "$dir/relatorio.md.tmp.$$" && mv -f "$dir/relatorio.md.tmp.$$" "$dir/relatorio.md"
}

_run_executar() { # <dir> — supervisor destacado: espera vaga, lança, vigia tetos
  local dir="$1" raiz proj id teto turnos segundos poll claude allow rc=0 estado motivo=""
  raiz="${dir%/*}"; id="${dir##*/}"; proj="${raiz%/.maestro/runs}"
  teto=$(_run_conf "$proj" teto MAESTRO_RUN_TETO 2)
  turnos=$(_run_conf "$proj" turnos MAESTRO_RUN_TURNOS 40)
  segundos=$(_run_conf "$proj" segundos MAESTRO_RUN_SEGUNDOS 1800)
  poll="${MAESTRO_RUN_POLL:-1}"; claude="${MAESTRO_CLAUDE_BIN:-claude}"
  while :; do
    _run_lock "$raiz"
    if _run_vaga "$raiz" "$dir" "$teto"; then _run_unlock "$raiz"; break; fi
    _run_unlock "$raiz"; sleep "$poll"
  done
  local -a args=(-p "$(cat "$dir/brief.md")" --max-turns "$turnos" --output-format stream-json --verbose)
  if [[ -f "$proj/.claude/settings.json" ]] && command -v jq >/dev/null 2>&1; then
    allow=$(jq -r '(.permissions.allow // []) | join(",")' "$proj/.claude/settings.json" 2>/dev/null || true)
    [[ -n "$allow" ]] && args+=(--allowedTools "$allow")
  fi
  [[ -f "$dir/sem_usuario" ]] && args+=(--setting-sources "project,local")
  set -m   # grupo de processos próprio: o estouro encerra o claude e os filhos dele
  (cd "$proj" && exec "$claude" "${args[@]}") > "$dir/transcrito.jsonl" 2> "$dir/stderr.log" < /dev/null &
  local cpid=$! inicio=$SECONDS
  set +m
  while kill -0 "$cpid" 2>/dev/null; do
    if (( SECONDS - inicio >= segundos )); then
      motivo="teto de tempo ($segundos s)"
      kill -TERM -- "-$cpid" 2>/dev/null || kill -TERM "$cpid" 2>/dev/null || true
      sleep 2; kill -KILL -- "-$cpid" 2>/dev/null || true
      break
    fi
    sleep "$poll"
  done
  wait "$cpid" 2>/dev/null || rc=$?
  if [[ -n "$motivo" ]]; then estado=estourou
  elif grep -q '"subtype":"error_max_turns"' "$dir/transcrito.jsonl" 2>/dev/null; then
    estado=estourou; motivo="teto de turnos ($turnos)"
  elif [[ $rc -eq 0 ]]; then estado=ok
  else estado=falhou; motivo="claude saiu com $rc"
  fi
  [[ -n "$motivo" ]] && _run_set "$dir" motivo "$motivo"
  _run_relatorio "$dir" "$id" "$estado" "$motivo"
  _run_set "$dir" estado "$estado"
}

_run_tokens() { # <texto> → tokens = (bytes + 3) / 4, inteiro (método documentado)
  local b
  b=$(printf '%s' "$1" | wc -c); b=$((b + 0))
  printf '%s %s\n' "$b" $(( (b + 3) / 4 ))
}

_run_tarefa() { # <proj> <arg...> → define _RUN_TAREFA (texto) e _RUN_TAREFA_DE (origem)
  local proj="$1"; shift
  local a="$*" f=""
  if [[ $# -eq 1 && "$a" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    if [[ -f "$proj/.maestro/tarefas/$a.md" ]]; then f="$proj/.maestro/tarefas/$a.md"
    elif [[ -f "$proj/.maestro/tarefas/$a" ]]; then f="$proj/.maestro/tarefas/$a"; fi
  fi
  if [[ -n "$f" ]]; then
    _RUN_TAREFA=$(cat "$f"); _RUN_TAREFA_DE="${f#"$proj"/}"
  else
    _RUN_TAREFA="$a"; _RUN_TAREFA_DE="tarefa (texto)"
  fi
}

_run_instrucoes() { # <texto da tarefa> → um nome por linha; rc 1 com nome inválido
  local linha lista n
  linha=$(printf '%s\n' "$1" | sed -n 's/^[[:space:]]*instrucoes:[[:space:]]*\[\(.*\)\][[:space:]]*$/\1/p' | head -n1)
  [[ -n "$linha" ]] || return 0
  IFS=',' read -r -a lista <<<"$linha"
  for n in "${lista[@]}"; do
    n="${n#"${n%%[![:space:]]*}"}"; n="${n%"${n##*[![:space:]]}"}"
    n="${n#[\"\']}"; n="${n%[\"\']}"
    [[ -z "$n" ]] && continue
    [[ "$n" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*\.md$ ]] || { printf '%s\n' "$n"; return 1; }
    printf '%s\n' "$n"
  done
}

_run_intent_resumo() { # <proj> → versão + primeiro item de cada seção do INTENT; vazio sem INTENT
  local f="$1/.maestro/INTENT.md" v
  [[ -f "$f" ]] || return 0
  v=$(awk -F': ' '/^-->$/ { exit } $1 == "version" { print $2; exit }' "$f")
  printf 'INTENT do projeto, v%s (resumo: primeiro item de cada seção; o arquivo inteiro está em .maestro/INTENT.md)\n' "${v:-?}"
  awk '
    /^-->$/ { body = 1; next }
    NR == 1 && $0 !~ /^<!-- maestro-intent/ { body = 1 }
    !body { next }
    /^## / { sec = substr($0, 4); visto = 0; next }
    sec != "" && !visto && /^- / { printf "- %s: %s\n", sec, substr($0, 3); visto = 1 }
  ' "$f"
}

# Monta o contexto inicial em _RUN_ROT[] (rótulo) e _RUN_TXT[] (conteúdo). O
# rodapé leva o id do run; o id tem tamanho fixo, então o rodapé de exemplo
# conta os mesmos bytes que o real.
_run_contexto() { # <proj> <id> — rc 1 com mensagem em _RUN_ERRO
  local proj="$1" id="$2" nomes n f resumo
  _RUN_ROT=("$_RUN_TAREFA_DE"); _RUN_TXT=("$_RUN_TAREFA"); _RUN_ERRO=""
  if ! nomes=$(_run_instrucoes "$_RUN_TAREFA"); then
    _RUN_ERRO="instrução com nome inválido '$(tail -n1 <<<"$nomes")' (só nome.md, sem barra)"; return 1
  fi
  while IFS= read -r n; do
    [[ -n "$n" ]] || continue
    f="$proj/.maestro/instrucoes/$n"
    [[ -f "$f" ]] || { _RUN_ERRO="a tarefa nomeia .maestro/instrucoes/$n, que não existe"; return 1; }
    _RUN_ROT+=(".maestro/instrucoes/$n"); _RUN_TXT+=("## Instrução: $n"$'\n\n'"$(cat "$f")")
  done <<<"$nomes"
  resumo=$(_run_intent_resumo "$proj")
  if [[ -n "$resumo" ]]; then _RUN_ROT+=(".maestro/INTENT.md (resumo)"); _RUN_TXT+=("## Direção"$'\n\n'"$resumo"); fi
  _RUN_ROT+=("rodapé do maestro run")
  _RUN_TXT+=("---"$'\n'"Ao terminar, escreva .maestro/runs/$id/resumo.md com no máximo 16 linhas: o que fez,"$'\n'"o que não verificou e o caminho do artefato. Faça só esta tarefa.")
}

_run_medir() { # <teto> — imprime a tabela no stdout; rc 1 acima do teto (_RUN_ERRO diz quanto e onde)
  local teto="$1" i bt b t total=0 onde="" maior="" maior_t=-1
  printf '%-40s %8s %8s\n' arquivo bytes tokens
  for i in "${!_RUN_TXT[@]}"; do
    bt=$(_run_tokens "${_RUN_TXT[$i]}"); b="${bt% *}"; t="${bt#* }"
    total=$((total + t))
    [[ -z "$onde" && $total -gt $teto ]] && onde="${_RUN_ROT[$i]}"
    (( t > maior_t )) && { maior_t=$t; maior="${_RUN_ROT[$i]}"; }
    printf '%-40s %8s %8s\n' "${_RUN_ROT[$i]}" "$b" "$t"
  done
  printf '%-40s %8s %8s\n' total '' "$total"
  printf 'teto: %s tokens · método: tokens = (bytes + 3) / 4, inteiro\n' "$teto"
  if (( total > teto )); then
    _RUN_ERRO="contexto inicial de $total tokens passou o teto de $teto em $((total - teto)); estourou em $onde (maior: $maior, $maior_t tokens)"
    return 1
  fi
}

_run_lancar() { # [--dry-run] [--sem-claude-usuario] <tarefa> — cria o run em fila, destaca o supervisor, imprime o id
  local seco=0 sem_usuario="${MAESTRO_RUN_SEM_USUARIO:-0}" proj raiz id dir teto i
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dry-run) seco=1; shift ;;
      --sem-claude-usuario) sem_usuario=1; shift ;;
      --) shift; break ;;
      -*) die validation "opção desconhecida '$1'" "maestro run --help" 1 ;;
      *) break ;;
    esac
  done
  [[ $# -gt 0 ]] || die validation "falta a tarefa" "maestro run --help" 1
  proj=$(_run_proj); raiz="$proj/.maestro/runs"
  teto=$(_run_conf "$proj" tokens MAESTRO_RUN_TOKENS 8000)
  _run_tarefa "$proj" "$@"
  _run_contexto "$proj" "00000000T000000-00000" || die validation "$_RUN_ERRO" "corrija a linha instrucoes: da tarefa" 1
  if (( seco )); then
    _run_medir "$teto" || { printf 'acima do teto: o run recusaria. Nada foi lançado.\n'; die validation "$_RUN_ERRO" "enxugue a instrução ou suba tokens= no .maestro/run.conf" 1; }
    printf 'dry-run: nada foi lançado.\n'
    return 0
  fi
  if ! _run_medir "$teto" > /dev/null; then
    _run_medir "$teto" >&2 || true
    die validation "$_RUN_ERRO" "enxugue a instrução ou suba tokens= no .maestro/run.conf" 1
  fi
  mkdir -p "$raiz" || die env "não consigo criar $raiz" "cheque permissões do projeto" 2
  [[ -f "$raiz/.gitignore" ]] || printf '*\n' > "$raiz/.gitignore"
  until id="$(date -u +%Y%m%dT%H%M%S)-$(printf '%05d' "$RANDOM")"; mkdir "$raiz/$id" 2>/dev/null; do :; done
  dir="$raiz/$id"
  printf '%s\n' "$_RUN_TAREFA" > "$dir/tarefa"
  _run_contexto "$proj" "$id"
  for i in "${!_RUN_TXT[@]}"; do
    (( i > 0 )) && printf '\n'
    printf '%s\n' "${_RUN_TXT[$i]}"
  done > "$dir/brief.md"
  [[ "$sem_usuario" == 1 ]] && : > "$dir/sem_usuario"
  _run_set "$dir" estado fila
  local -a sup=(nohup bash "$REPO_DIR/bin/maestro" run --_executar "$dir")
  command -v setsid >/dev/null 2>&1 && sup=(setsid "${sup[@]}")
  "${sup[@]}" < /dev/null > "$dir/supervisor.log" 2>&1 &
  disown 2>/dev/null || true
  printf '%s\n' "$id"
}

_RUN_FLUXOS='fix feature refactor ship audit verify codereview custom'

_run_despacho() { # sai 0 e imprime ligado|desligado (nunca erro: desligado é o fluxo de hoje)
  local proj; proj=$(_run_proj)
  if [[ "${MAESTRO_OFF:-0}" == 1 || "${MAESTRO_DESPACHO:-1}" == 0 ]] \
     || { [[ -f "$proj/.maestro/run.conf" ]] && grep -qx 'despacho=0' "$proj/.maestro/run.conf"; }; then
    printf 'desligado\n'
  else
    printf 'ligado\n'
  fi
}

_run_nova() { # <nome> --fluxo F --pronto T [--instrucoes a.md,b.md] [--] <descrição...>
  local nome="${1:-}" fluxo="" pronto="" instr="" proj f
  [[ "$nome" =~ ^[a-z0-9][a-z0-9-]{0,47}$ ]] \
    || die validation "nome de tarefa inválido '$nome' (a-z, 0-9 e -, até 48)" "maestro run --help" 1
  shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --fluxo) fluxo="${2:-}"; shift 2 || shift ;;
      --pronto) pronto="${2:-}"; shift 2 || shift ;;
      --instrucoes) instr="${2:-}"; shift 2 || shift ;;
      --) shift; break ;;
      -*) die validation "opção desconhecida '$1'" "maestro run --help" 1 ;;
      *) break ;;
    esac
  done
  [[ " $_RUN_FLUXOS " == *" $fluxo "* && -n "$fluxo" ]] \
    || die validation "--fluxo tem de ser um de: $_RUN_FLUXOS" "maestro run --help" 1
  [[ -n "${pronto//[[:space:]]/}" ]] || die validation "falta --pronto (critério de pronto)" "maestro run --help" 1
  [[ $# -gt 0 && -n "${*//[[:space:]]/}" ]] || die validation "falta a descrição da tarefa" "maestro run --help" 1
  [[ "$pronto" != *$'\n'* ]] || die validation "--pronto é uma linha só" "maestro run --help" 1
  proj=$(_run_proj); f="$proj/.maestro/tarefas/$nome.md"
  [[ ! -e "$f" ]] || die validation "a tarefa $nome já existe em .maestro/tarefas/" "escolha outro nome ou rode: maestro run $nome" 1
  mkdir -p "$proj/.maestro/tarefas" || die env "não consigo criar .maestro/tarefas" "cheque permissões do projeto" 2
  {
    printf '# Tarefa: %s\n\n' "$nome"
    printf 'fluxo: %s\n' "$fluxo"
    [[ -n "$instr" ]] && printf 'instrucoes: [%s]\n' "$instr"
    printf 'pronto: %s\n\n' "$pronto"
    printf '%s\n' "$*"
  } > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
  _run_lancar "$nome"
}

_run_status() {
  local raiz d n=0
  raiz="$(_run_proj)/.maestro/runs"
  for d in "$raiz"/*/; do
    d="${d%/}"; [[ -f "$d/estado" ]] || continue
    n=$((n + 1))
    printf '%s  %-8s  %s\n' "${d##*/}" "$(cat "$d/estado")" "$(head -c 60 "$d/tarefa" | head -n1)"
  done
  [[ $n -gt 0 ]] || printf 'nenhum run neste projeto\n'
}

cmd_run() {
  case "${1:-}" in
    --status) _run_status ;;
    --relatorio)
      local id="${2:-}" f
      [[ "$id" =~ ^[0-9A-Za-z-]+$ ]] || die validation "id de run inválido" "maestro run --status" 1
      f="$(_run_proj)/.maestro/runs/$id/relatorio.md"
      [[ -f "$f" ]] || die validation "run '$id' sem relatório (ainda na fila ou rodando?)" "maestro run --status" 1
      cat "$f" ;;
    --_executar) _run_executar "${2:?}" ;;
    --despacho) _run_despacho ;;
    --tarefa) shift; _run_nova "$@" ;;
    ""|-h|--help)
      printf 'maestro run [--dry-run] [--sem-claude-usuario] <tarefa> | --status | --relatorio <id>\n'
      printf 'maestro run --tarefa <nome> --fluxo <f> --pronto <critério> [--instrucoes a.md,b.md] -- <descrição>\n'
      printf 'maestro run --despacho   (ligado|desligado)\n' ;;
    --dry-run|--sem-claude-usuario|--) _run_lancar "$@" ;;
    -*) die validation "opção desconhecida '$1'" "maestro run --help" 1 ;;
    *) _run_lancar "$@" ;;
  esac
}
