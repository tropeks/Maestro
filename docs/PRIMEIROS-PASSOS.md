# Primeiros passos com `maestro run`

`maestro run` lança uma tarefa num gerente headless (`claude -p`) com contexto limpo e volta na hora
com o id do run (INTENT v7, Resultado). Este guia diz o que o run carrega, como medir antes de
lançar e o que ele herda da máquina além disso.

## A tarefa e as instruções

A tarefa é texto (`maestro run "escreva a proposta"`) ou um arquivo `.maestro/tarefas/<nome>.md`
(`maestro run proposta`). Ela nomeia as instruções que usa numa linha própria:

```
instrucoes: [proposta.md, tom.md]
```

Cada nome é um arquivo de `.maestro/instrucoes/` (só `nome.md`, sem barra). O contexto inicial do
run é, nesta ordem e nada mais:

1. o texto da tarefa;
2. cada instrução nomeada, na ordem da lista;
3. o resumo do INTENT do projeto: a versão e o primeiro item (`- `) de cada seção de
   `.maestro/INTENT.md` (o run pode abrir o arquivo inteiro se precisar);
4. o rodapé do Maestro (onde escrever o `resumo.md`).

Tarefa sem a linha `instrucoes:` não leva instrução nenhuma. Nome que não existe ou que tem barra
é recusado antes de criar o run.

## Teto de tokens

O contexto inicial tem teto de **8000 tokens** por padrão. Mude com `tokens=<n>` em
`.maestro/run.conf` ou com a variável `MAESTRO_RUN_TOKENS` (a variável vence o arquivo).

Método de contagem, inteiro e sem rede: `tokens = (bytes + 3) / 4`, com `bytes` em UTF-8 de cada
parte (a divisão por 4, arredondada para cima). É estimativa, não o tokenizador do modelo: serve
para barrar instrução grande demais, sempre pelo mesmo número.

Acima do teto, `maestro run` recusa **antes de lançar**, sai 1 e diz o total, quanto passou, em
qual arquivo o teto estourou e qual é o maior. Nada é truncado em silêncio.

## Medir antes: `--dry-run`

```
maestro run --dry-run proposta
```

Mostra cada arquivo que seria carregado, com bytes e tokens, o total e o teto. Não cria run e não
lança nada. Acima do teto, mostra a tabela e sai 1.

## O que o run herda além disso

O teto mede só o contexto que o Maestro monta. O `claude -p` do run roda no diretório do projeto e
carrega por conta própria o que o Claude Code carrega em qualquer sessão:

- o `CLAUDE.md` do projeto (e de `.claude/CLAUDE.md`, `CLAUDE.local.md` e dos diretórios acima);
- o `CLAUDE.md` do usuário (`~/.claude/CLAUDE.md`);
- as configurações do usuário (`~/.claude/settings.json`) e do projeto (`.claude/settings.json`),
  com os plugins habilitados nelas (o próprio Maestro, por exemplo), seus hooks e skills, e os
  servidores MCP configurados;
- as permissões: o run passa `--allowedTools` com a lista `permissions.allow` do
  `.claude/settings.json` do projeto e nunca passa `--dangerously-skip-permissions`.

## Não herdar o `CLAUDE.md` do usuário

```
maestro run --sem-claude-usuario proposta
```

(ou `MAESTRO_RUN_SEM_USUARIO=1`). O run passa `--setting-sources project,local` ao `claude`: fica
de fora a fonte `user`, isto é, `~/.claude/CLAUDE.md`, `~/.claude/settings.json` e o que só está
habilitado ali (plugins, hooks e MCP do usuário). O `CLAUDE.md` e o `.claude/settings.json` do
projeto continuam. Ressalva: o Maestro confere que a flag vai ao `claude`; que o Claude Code deixe
de ler o `CLAUDE.md` do usuário com ela é o comportamento documentado da opção, não um teste desta
suíte.

## Despachar pela conversa: `/tarefa`

Na conversa principal, `/tarefa <descrição>` (comando do plugin, `commands/tarefa.md`) faz a
conversa só despachar: ela escolhe nome, fluxo, instruções e critério de pronto e roda

```
maestro run --tarefa <nome> --fluxo <fluxo> --pronto "<critério>" [--instrucoes a.md,b.md] -- <descrição>
```

que grava `.maestro/tarefas/<nome>.md` (linhas `fluxo:`, `instrucoes:`, `pronto:` e a descrição) e
lança o run. Nome repetido, fluxo fora de `fix feature refactor ship audit verify codereview custom`
ou critério vazio são recusados antes de gravar.

Quando o run termina, o **próximo prompt** recebe uma linha só, posta pelo hook `UserPromptSubmit`
(bash puro, até 200 bytes):

```
[maestro] run <id> · ok · relatório: .maestro/runs/<id>/relatorio.md (leia só se o dono pedir)
```

Cada run é avisado uma vez, o mais antigo primeiro. A conversa só lê o relatório quando o dono pede
ou quando o estado não é `ok`.

Desligar: `MAESTRO_OFF=1`, `MAESTRO_DESPACHO=0` ou `despacho=0` em `.maestro/run.conf`. Desligado,
o hook não avisa (o aviso pendente sai quando religar), `maestro run --despacho` diz `desligado` e
`/tarefa` faz a tarefa na própria conversa, como antes.
