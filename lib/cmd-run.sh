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

_run_lancar() { # <tarefa> — cria o run em fila, destaca o supervisor, imprime o id
  local tarefa="$1" proj raiz id dir
  proj=$(_run_proj); raiz="$proj/.maestro/runs"
  mkdir -p "$raiz" || die env "não consigo criar $raiz" "cheque permissões do projeto" 2
  [[ -f "$raiz/.gitignore" ]] || printf '*\n' > "$raiz/.gitignore"
  until id="$(date -u +%Y%m%dT%H%M%S)-$(printf '%05d' "$RANDOM")"; mkdir "$raiz/$id" 2>/dev/null; do :; done
  dir="$raiz/$id"
  printf '%s\n' "$tarefa" > "$dir/tarefa"
  cat > "$dir/brief.md" <<B
$tarefa

---
Ao terminar, escreva .maestro/runs/$id/resumo.md com no máximo 16 linhas: o que fez,
o que não verificou e o caminho do artefato. Faça só esta tarefa.
B
  _run_set "$dir" estado fila
  local -a sup=(nohup bash "$REPO_DIR/bin/maestro" run --_executar "$dir")
  command -v setsid >/dev/null 2>&1 && sup=(setsid "${sup[@]}")
  "${sup[@]}" < /dev/null > "$dir/supervisor.log" 2>&1 &
  disown 2>/dev/null || true
  printf '%s\n' "$id"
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
    ""|-h|--help) printf 'maestro run <tarefa> | --status | --relatorio <id>\n' ;;
    -*) die validation "opção desconhecida '$1'" "maestro run --help" 1 ;;
    *) _run_lancar "$*" ;;
  esac
}
