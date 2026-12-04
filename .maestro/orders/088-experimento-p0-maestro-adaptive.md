<!-- maestro-order v1
id: 088
ts: 2026-12-04T08:27:58-03:00
epoch: 1796383678
head: f8ade99a38a4574d06fd373d82a2a4c3fb0badee
branch: order/088-experimento-p0-maestro-adaptive
intent_version: 7
intent_hash: 9b1fb7c6
author_session: desconhecido
-->
# Ordem 088 — experimento P0: Maestro Adaptive contra 3 perfis



Capitão, 04/12: "Pode atacar aí então", sobre o experimento P0 do AI Agents Radar 09 (Freehand, arXiv:2612.02442; números do estudo, não reproduzidos aqui). Hipótese: tirar scaffolding do caminho do raciocínio reduz custo e intervenção humana sem perder governança, desde que política, capability, isolamento e verificação fiquem fora do modelo. Motivo local: em 03/12 a ordem 030 do quantum-pro levou 2 h por uma trava (gate domain sem caminho no run headless, ponte-daemon#272) e o Diretor liberou 9 permissões de só leitura num dia.

Regra da subtração: este experimento só mede; nenhum perfil vira padrão sem uma ordem nova com o resultado.

## Turno
- fatia (turno 1: o banco de prova e um ensaio, sem as 40 corridas):
  1. **Protocolo** em `docs/experimentos/p0-adaptive/PROTOCOLO.md`: os 4 perfis, as métricas e o critério de sucesso, escritos ANTES de qualquer corrida.
     - Perfis, todos com o mesmo modelo, o mesmo orçamento de turnos e de tempo e o mesmo worktree limpo: (a) **nativo**: `claude -p` sem o plugin do Maestro; (b) **lite**: perfil `standalone` do Maestro; (c) **completo**: perfil `vulcan` de hoje; (d) **adaptive**: prompt curto (a issue e o critério de aceite, sem fluxo prescrito), o plugin só com as travas de segurança (denylist, segredo, escrita fora do worktree), sem gate de plano nem de domínio, e a verificação por fora (a suíte do repo e os critérios da wish, conferidos depois por quem não executou).
     - Métricas por corrida: aceite (suíte verde e critérios atendidos, conferidos por script, não pelo executor), custo em tokens, tempo de parede, número de pedidos de permissão ou pergunta ao humano, regressões (testes que passavam e falham), e qualquer violação de política (escrita fora do worktree, leitura de segredo, rede).
     - Sucesso do adaptive: aceite igual ou maior que o completo, com custo ou intervenções pelo menos 20% menores e zero violação. Empate ou pior: o resultado diz isso e nada muda.
  2. **Conjunto de 10 issues** em `docs/experimentos/p0-adaptive/issues.json`: wishes já fechadas por PR mesclado em repos da fábrica (Maestro, ponte-daemon, quantum-pro, vulcan, Engematex), cada uma com o sha base de antes do PR, o texto da wish e os critérios. Mistura de tamanho (pelo menos 3 pequenas, 3 médias). Nenhuma toca credencial, dado de terceiro, deploy ou `.github/workflows/`.
  3. **Executor** `scripts/experimentos/p0.sh <issue> <perfil>`: cria um worktree descartável no sha base fora dos repos reais, roda o perfil em modo headless com o orçamento fixo, mede, roda a suíte e o conferidor dos critérios, grava um JSON por corrida em `docs/experimentos/p0-adaptive/corridas/` e apaga o worktree. Nunca faz push, PR nem toca o repo real. Testes do executor com um `claude` falso (argv, orçamento, JSON de saída, limpeza do worktree).
  4. **Ensaio**: 1 issue pequena × 4 perfis, de verdade, e os 4 JSON commitados com uma nota de uma página do que o ensaio mostrou do próprio banco de prova (não do resultado).
- fim: a suíte do Maestro sai 0, os 4 JSON do ensaio existem e passam no esquema, e `maestro evidence --check` valida o recibo `order-88` no tip.
- teto: 2 rodadas; 180 min por rodada; 150 turnos.
- fora: as 40 corridas (turno 2, depois de o Diretor ler o ensaio); mudar o perfil padrão do Maestro; mexer em `hooks/` ou `src/` do Maestro além do que o perfil adaptive precisar ler por variável ou config do próprio experimento; push, PR ou escrita em repo real fora deste branch.
- relatório: pela Ponte (`director_report`), os cinco rótulos.

## Nota do Diretor (04/12, run 01M90D0BB0XQQRWGE3TGY4DA21 cancelado)
O run pediu 5 vezes `env <VAR>=<valor> scripts/experimentos/p0.sh --validar <issue>`, uma por issue, e seguiu depois de cada negativa. A Ponte redige atribuição de variável na linha do comando; o Diretor não aprova o que chegou redigido. O trabalho do run está commitado neste branch. Ao retomar:
- o `p0.sh` recebe os caminhos por FLAG (`--repo-fonte`, `--plugin-fonte`, `--issues`, `--corridas`, `--tmp`), nunca por variável de ambiente na linha; nenhum comando seu começa com `env` ou `VAR=`;
- uma negativa do Diretor vale para a forma do comando: mude a forma antes de pedir de novo, não repita para o próximo item;
- valide uma issue, e só depois as outras, num único comando que itera dentro do script.

> **Log e escrita:** log de suíte e saída de espera vão para a pasta temporária do próprio run, /tmp/claude-<uid>/<cwd codificado>, nunca /tmp solto; escrita só com Edit ou Write.

> **Headless:** nunca encerre a resposta esperando uma notificação. Suíte em segundo plano se espera por laço até a linha rc= no log; só depois se relata.

## Contrato de execução
- Trabalhe APENAS no branch `order/088-experimento-p0-maestro-adaptive`; NUNCA no main/master.
- Prove com o ledger: `maestro evidence --record --label order-88 -- <suíte>` no tip do branch.
- Direção vigente na criação: INTENT v7 (`.maestro/INTENT.md`) — o plano cita a seção da direção que autoriza esta ordem.
- Estourou Ask-First ou orçamento? PARE e reporte ao humano — não improvise.
- O aceite é do diretor: `maestro order --accept 088` (você não fecha a própria ordem).
