---
description: "Explora uma decisão difícil de reverter: N propostas independentes (padrão 3), cada uma de um subagente que não vê as outras, comparadas numa tabela que recomenda uma"
argument-hint: "<a decisão a explorar>"
---

# /maestro:explorar — N propostas independentes, comparadas

O dono pediu exploração (wish tropeks/Maestro#79). Vale só por pedido explícito dele: `/explorar`,
`/maestro:explorar` ou `#explorar` no prompt. Nunca abra este fluxo por conta própria; sem o pedido,
o `maestro decide` recusa o workflow `explorar`. Decisão a explorar: `$ARGUMENTS`.

## 1. Registre a decisão

```
maestro decide --session <id> --workflow explorar --mode subagent --agents engenheiro --reason "<a decisão, curta>"
```

N é o `n` do workflow `explorar` em `config/routing-table.yaml` (padrão 3). O dono pode pedir outro
número de 2 a 5 na mensagem. `--mode direct` é recusado: as propostas saem de subagentes.

## 2. As N propostas, em paralelo e às cegas

Na **mesma mensagem**, dispare N chamadas do Agent com `subagent_type: maestro:engenheiro`. Cada
uma é um contexto separado, e o prompt de cada uma leva **só** a decisão, as restrições e os arquivos
que importam, mais o pedido: "proponha UMA solução, com risco, custo, complexidade, reversibilidade
e a evidência que a sustenta". Nenhum prompt cita outra proposta, e nenhum subagente recebe o
resultado de outro. Não divida a tarefa em partes: cada um resolve o problema inteiro.

O hook `pre-agent.sh` grava um `delegation phase=started` por disparo; `maestro delegation --session
<id>` deve mostrar `started: N`.

## 3. A comparação

Com as N propostas de volta, dispare **um** Agent com `subagent_type: maestro:revisor` (read-only e
autor de nenhuma delas), com as N propostas rotuladas A, B, C… e o pedido de devolver esta tabela:

| proposta | risco | custo | complexidade | reversibilidade | evidência |
|---|---|---|---|---|---|
| A | … | … | … | … | … |

e, abaixo dela, **uma** recomendação com o motivo numa linha. Mostre a tabela e a recomendação ao
dono. Quem escolhe é ele; este fluxo não implementa nada.

## 4. Registre o desfecho

```
maestro outcome --session <id> accepted
```

O custo em tokens sai do transcrito da sessão (ou `--tokens N`). O `maestro retro` mostra o custo
da exploração numa linha própria, separada do custo por tarefa aceita dos outros fluxos.
