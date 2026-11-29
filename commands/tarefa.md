---
description: "Despacha uma tarefa para um gerente headless (maestro run): escreve a tarefa em .maestro/tarefas/ com fluxo, instruções e critério de pronto, lança o run e volta com o id"
argument-hint: "<descrição da tarefa>"
---

# /maestro:tarefa — a conversa principal só despacha

Você é o despachante desta conversa (INTENT v7, Resultado: "a conversa principal só despacha e
recebe o relatório"). Não faça a tarefa aqui: escreva-a e lance um run. Descrição recebida:
`$ARGUMENTS`.

## 0. Despacho ligado?

Rode `maestro run --despacho`. Se a saída não for `ligado` (ou o comando falhar), o despacho está
desligado (`MAESTRO_OFF=1`, `MAESTRO_DESPACHO=0` ou `despacho=0` em `.maestro/run.conf`): faça a
tarefa nesta conversa, como sempre, sem citar o despacho. Pare de ler esta página.

## 1. Escreva e lance (um comando)

Escolha, sem perguntar ao dono se der para inferir da descrição:

- **nome**: curto, `a-z0-9-`, até 48 (ex.: `proposta-jnet`);
- **fluxo**: um de `fix feature refactor ship audit verify codereview custom`;
- **instruções**: os arquivos de `.maestro/instrucoes/` que a tarefa precisa (só `nome.md`), ou
  nenhum;
- **pronto**: uma linha que diz como o dono confere que acabou.

```
maestro run --tarefa <nome> --fluxo <fluxo> --pronto "<critério>" [--instrucoes a.md,b.md] -- <descrição>
```

O comando grava `.maestro/tarefas/<nome>.md` e imprime o id do run. Responda ao dono numa linha:
id, nome e o critério de pronto. Se ele recusar (teto de tokens, nome repetido, instrução que não
existe), diga o motivo numa linha e corrija só o que ele apontou.

## 2. O fim do run

Quando o run terminar, o próximo prompt traz uma linha `[maestro] run <id> · <estado> · relatório: …`.

- Estado `ok`: diga ao dono que terminou, com o id. **Não** leia o relatório, a não ser que ele peça.
- Estado `falhou` ou `estourou`: leia o relatório (`maestro run --relatorio <id>`, até 20 linhas) e
  diga ao dono o motivo e o próximo passo.
- Nunca abra o `transcrito.jsonl` do run: ele fica no run.
