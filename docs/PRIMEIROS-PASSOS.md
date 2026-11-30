# Primeiros passos

Do zero à primeira tarefa aceita, numa máquina sem nada além do Claude Code. Serve para projeto
de código e para serviço que não é código (relatório, documento, planilha). *English:
[GETTING-STARTED.md](GETTING-STARTED.md).*

## 1. Instalar

Dependências: `git`, `bash`, `jq`, `flock`, `gawk` e [Bun](https://bun.sh), mais o Claude Code.

```bash
git clone https://github.com/tropeks/Maestro maestro   # qualquer pasta serve
ln -s "$PWD/maestro/bin/maestro" ~/.local/bin/maestro   # o CLI no PATH
claude   # dentro do Claude Code:
# /plugin marketplace add /caminho/do/maestro   (a pasta onde você clonou)
# /plugin install maestro@maestro
```

Confira com `maestro doctor`: ele diz o que falta e como consertar.

## 2. `maestro init`

Dentro do diretório do projeto:

```bash
cd ~/trabalho/relatorio-mensal
maestro init
```

Ele pergunta só duas coisas, e Enter aceita o padrão:

- **tipo do projeto**: `codigo` (padrão) ou `servico`;
- **nome do projeto**: o nome do diretório, se você não digitar outro.

E cria, sem sobrescrever nada que já exista:

- `~/.maestro/config.yaml` (configuração da máquina, com `logs/` e `sessions/`);
- `.maestro/INTENT.md`, a direção do projeto: seis seções (Problema, Público, Resultado,
  Prioridades, Limites, Fora de escopo) com um texto de modelo que `maestro intent --check` aceita.

Troque o modelo pelo seu e suba a versão com `maestro intent --bump`. Rodar `maestro init` de novo
é seguro: o que existe fica como está. Sem perguntar: `maestro init --tipo servico --nome "Relatório"`.

## 3. A primeira tarefa

Na conversa do Claude Code, peça a tarefa como sempre. O Maestro roteia: decide o fluxo e o modelo
mais barato que dá conta, e registra a decisão. Para lançar a tarefa num gerente headless, com
contexto limpo, e voltar na hora:

```bash
maestro run "escreva o relatório de novembro a partir de dados/novembro.csv"
maestro run --status          # fila | rodando | ok | falhou | estourou
maestro run --relatorio <id>  # o relatório do run, até 20 linhas
```

Na conversa, `/tarefa <descrição>` faz o mesmo. Instruções por tarefa, teto de tokens e o que o run
herda da máquina (inclusive `--sem-claude-usuario`): [RUN.md](RUN.md).

## 4. Ver o retro

```bash
maestro retro            # últimos 14 dias: decisões, desfechos, custo por tarefa aceita
maestro retro --days 30
```

Na conversa, `/maestro:retro` lê o mesmo relatório e propõe ajustes concretos.

## 5. Desligar

```bash
MAESTRO_OFF=1 claude
```

Com `MAESTRO_OFF=1` todo hook sai na primeira linha: o Claude Code roda como se o Maestro não
estivesse instalado. Para tirar de vez: `/plugin uninstall maestro@maestro`. Se algo quebrar, o
Maestro degrada para o fluxo manual; nunca bloqueia o seu trabalho.
