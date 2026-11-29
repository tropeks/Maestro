#!/usr/bin/env bash
# maestro lib/cmd-init.sh — `maestro init` (wish tropeks/Maestro#75, INTENT v7:
# "a instalação limpa e a documentação de primeiros passos são compromisso").
#
# Pergunta só duas coisas — o tipo do projeto (codigo|servico) e o nome — e o
# resto tem padrão. Cria, sem sobrescrever nada que já exista:
#   - a configuração mínima da máquina em $MAESTRO_HOME (config.yaml, logs/, sessions/);
#   - dentro de um diretório de projeto, `.maestro/INTENT.md` de modelo, com as
#     seis seções preenchidas por padrão, que `maestro intent --check` aceita;
#   - `.maestro/project.yaml` com `project_type: <tipo>`, que o gate lê (wish #77).
# Fora de projeto (diretório = $HOME), só a configuração da máquina.
# Sourced por bin/maestro via _init_lib_load, depois de core-intent.sh e
# cmd-intent.sh (usa _intent_file, _intent_write_v1 e _intent_action_report).

_init_ask() { # <pergunta> <padrão> → resposta (padrão se vazia ou sem stdin)
  local q="$1" def="$2" ans=""
  printf '%s [%s]: ' "$q" "$def" >&2
  IFS= read -r ans || ans=""
  ans="${ans#"${ans%%[![:space:]]*}"}"; ans="${ans%"${ans##*[![:space:]]}"}"
  printf '%s' "${ans:-$def}"
}

_init_home() { # <home> — configuração mínima da máquina, sem sobrescrever
  local h="$1" cfg="$1/config.yaml"
  mkdir -p "$h/logs" "$h/sessions" 2>/dev/null \
    || die env "não consigo criar $h" "cheque permissões (ou MAESTRO_HOME)" 2
  if [[ -e "$cfg" ]]; then
    printf 'máquina: %s já existe — mantido\n' "$cfg"
    return 0
  fi
  cat > "$cfg.tmp.$$" <<'CFG' && mv -f "$cfg.tmp.$$" "$cfg" \
    || { rm -f "$cfg.tmp.$$"; die env "falha ao gravar $cfg" "cheque permissões" 2; }
# maestro — configuração desta máquina (criada por `maestro init`).
# Mude com `maestro upgrade --set chave=valor`.
update_check: true
auto_upgrade: true
update_channel: stable
update_interval_hours: 24
CFG
  printf 'máquina: %s criado\n' "$cfg"
}

_init_intent_body() { # <tipo> <nome> <arquivo-corpo> — as seis seções com texto padrão
  local tipo="$1" nome="$2" bt="$3" o_que entrega prova
  if [[ "$tipo" == "servico" ]]; then
    o_que="serviço"; entrega="o documento, a planilha ou o relatório pedido"
    prova="o artefato entregue é a evidência do aceite"
  else
    o_que="código"; entrega="a mudança no código, com teste"
    prova="o teste que passa é a evidência do aceite"
  fi
  cat > "$bt" <<BODY || die env "falha ao gravar $bt" "" 2
# Direção — $nome

Modelo criado por \`maestro init\` (tipo: $tipo). Troque cada item pelo seu e
suba a versão com \`maestro intent --bump\` quando o conteúdo mudar.

## Problema

- $nome é trabalho de $o_que que hoje depende de fazer tudo à mão, sem registro do que foi decidido.

## Público

- O dono desta instância do Maestro, que pede as tarefas e aceita o resultado.

## Resultado

- Cada tarefa pedida termina com $entrega, e $prova.

## Prioridades

1. Nunca bloquear trabalho: se o Maestro falhar, o trabalho segue à mão.
2. Custo proporcional à tarefa: o modelo mais barato que dá conta.

## Limites

- Nada irreversível (apagar dado, gastar, publicar) sem o dono confirmar.

## Fora de escopo

- O que não estiver no Resultado acima entra primeiro por mudança deste arquivo.
BODY
}

cmd_init() { # wish #75: pergunta tipo e nome; cria ~/.maestro e .maestro/INTENT.md sem sobrescrever
  local proj="${CLAUDE_PROJECT_DIR:-$PWD}" tipo="" nome="" sid=""
  while (( $# )); do
    case "$1" in
      --tipo)    tipo="${2:-}"; shift ;;
      --nome)    nome="${2:-}"; shift ;;
      --project) proj="${2:-}"; shift ;;
      --session) sid="${2:-}"; shift ;;
      *) die validation "flag desconhecida '$1'" \
           "maestro init [--tipo codigo|servico] [--nome <nome>] [--project d]" 1 ;;
    esac
    shift
  done
  [[ -d "$proj" ]] || die validation "diretório de projeto não existe: $proj" "crie-o ou use --project" 1
  proj=$(cd -P -- "$proj" && pwd)

  # shellcheck source=hooks/lib/common.sh
  source "$REPO_DIR/hooks/lib/common.sh"

  local home_real="" em_projeto=1
  home_real=$(cd -P -- "$HOME" 2>/dev/null && pwd) || home_real="$HOME"
  [[ "$proj" == "$home_real" || "$proj" == "/" ]] && em_projeto=0

  local f; f=$(_intent_file "$proj")
  if (( em_projeto )) && [[ ! -e "$f" ]]; then
    [[ -n "$tipo" ]] || tipo=$(_init_ask "tipo do projeto (codigo|servico)" "codigo")
    case "$tipo" in codigo|servico) ;; *)
      die validation "tipo inválido '$tipo' (esperado codigo|servico)" "maestro init --tipo codigo" 1 ;;
    esac
    [[ -n "$nome" ]] || nome=$(_init_ask "nome do projeto" "$(basename -- "$proj")")
    [[ "$nome" =~ ^[^[:cntrl:]]{1,80}$ ]] || die validation "nome vazio, longo ou com controle" \
      "até 80 caracteres imprimíveis" 1
  fi

  _init_home "$MAESTRO_HOME"

  if (( ! em_projeto )); then
    printf 'projeto: %s não é diretório de projeto — rode maestro init dentro dele\n' "$proj"
    return 0
  fi
  if [[ -e "$f" ]]; then
    printf 'projeto: %s já existe — mantido (maestro intent --check confere)\n' "$f"
    return 0
  fi
  mkdir -p "${f%/*}" 2>/dev/null || die env "não consigo criar ${f%/*}" "cheque permissões" 2
  local bt="${f%/*}/.INTENT.body.$$"
  _init_intent_body "$tipo" "$nome" "$bt"
  _intent_write_v1 "$proj" "$sid" "$f" "$bt"
  # wish #77: o tipo que o gate lê (servico abre documento e planilha sem decisão)
  local pt="${f%/*}/project.yaml"
  [[ -e "$pt" ]] || printf '# maestro — tipo do projeto (codigo|servico), lido pelo gate\nproject_type: %s\n' \
    "$tipo" > "$pt" || die env "falha ao gravar $pt" "cheque permissões" 2
  log_event intent ${sid:+session_id="$sid"} n=1 via=manual
  printf 'projeto: %s criado (v1, tipo %s)\n' "$f" "$tipo"
  _intent_action_report check "$f" || :
  printf 'próximo: maestro run "<sua primeira tarefa>" · docs/PRIMEIROS-PASSOS.md\n'
  return 0
}
