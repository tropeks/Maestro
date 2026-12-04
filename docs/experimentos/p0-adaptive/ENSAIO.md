# P0 — o que o ensaio mostrou do banco (ordem 088, turno 1)

Ensaio de 04/12: `maestro-73` (P) × 4 perfis, `claude` 2.1.318 real, dentro da
sandbox do run. Esta nota é sobre o instrumento. Uma issue com uma repetição não
compara perfil, e nada aqui deve ser lido assim.

## O banco funcionou

- Os quatro JSON em `corridas/` passam no esquema (`p0.sh --conferir-json`),
  todos `valida:true`, sem violação e sem contaminação detectadas.
- `--validar todas`: as 10 issues reprovam na base e passam na solução. A
  `maestro-78` reprovava na solução por defeito do conferidor (rodava o `retro`
  sem log nenhum); corrigido e revalidado sozinha.
- O `claude` real autentica de dentro da sandbox.

## Defeitos achados e corrigidos

| defeito | efeito | quando entrou a correção |
|---|---|---|
| bloqueio de hook aparece também em `permission_denials` | trava contada como intervenção, contra o protocolo | depois de `nativo`, `lite` e `completo` |
| `MAESTRO_HOME` do run sem `sessions/` | o gate imprimia erro de arquivo ausente antes de bloquear | depois dos mesmos três |
| suíte em série (~30 min por árvore) | o ensaio não caberia no teto | antes de todas |
| executor podia escrever na área do run ou ler o repo real sem registro | base adulterável, solução à vista | antes de todas |

**Os JSON de `lite` e `completo` ficaram como saíram.** Neles `intervencoes`
inclui as travas: `lite` grava 10 com 7 travas (3 pedidos, pela subtração);
`completo` grava 8 com 6 travas (2: o `maestro decide` e um `python3`, lidos no
transcrito). A correção tem teste com o `claude` falso; o transcrito real não foi
recalculado. `nativo` não tem trava; `adaptive` já saiu com o banco corrigido.

## Defeitos achados e NÃO corrigidos (decidir antes das 40)

1. **`completo` travou por forma de comando.** O executor chamou
   `bin/maestro decide` (o do worktree, porque a issue é do próprio Maestro). A
   lista só libera `maestro` e o caminho do snapshot: negado, o gate barrou as 6
   edições e a corrida terminou com 0 arquivo mudado. O `aceite:false` dessa
   corrida mede a lista de ferramentas do banco tanto quanto o perfil.
2. **`aceite` e `regressoes` divergem.** No `lite`, `aceite:true` com uma
   regressão (`test-session-start.sh`): o executor trocou o texto e o teste junto.
   O critério de sucesso não olha regressão.
3. **Regressão por arquivo conta a mesma causa três vezes.** No `adaptive`,
   `test-env-leak-guard` e `test-order-048-papercuts` rodam
   `test-session-start.sh` por dentro.
4. **10 arquivos de teste já falham na base nesta sandbox** (update, telemetria,
   instalação limpa, prova da Ponte, reserva de ordem, papercuts 026). Não
   discriminam nada, e `test-telemetry.sh` é justamente área da `maestro-73`.
   Causa não diagnosticada.
5. **Conferidor mais específico que a wish.** O da `maestro-73` exige o
   `graph-refresh` sem `~/dev`; a wish diz "os arquivos que o PR toca", que o
   executor não tem como saber.
6. **Pedido de ajuda sem interrogação não é contado.** O `completo` terminou
   pedindo para ser destravado ("Para destravar, uma destas") e
   `termina_perguntando` ficou 0.
7. **Ruído do repo base.** O gate avisou "zona congelada por work order" por
   causa das ordens versionadas no próprio Maestro. Os plugins embutidos do CLI
   (`cc-plugin-*`) carregam nos quatro.

## Tempo e custo do instrumento

| perfil | `claude` (s) | corrida inteira (aprox.) |
|---|---|---|
| nativo | 54 | 16 min, com a suíte da base |
| lite | 127 | 10 min |
| completo | 59 | 8 min |
| adaptive | 44 | 10 min |

Quase todo o relógio é a verificação. Pela mesma taxa, 40 corridas mais 10 bases
dão **7 a 8 h**, muito acima de um teto de 180 min: o turno 2 precisa de várias
rodadas, de rodar no host, ou de uma verificação mais barata. O teto de 1200 s e
60 turnos ficou folgado nesta issue (máximo 127 s e 46 turnos).

A suíte em paralelo (6 por vez, falha repetida sozinha) pode esconder um teste
que só passa sob concorrência; não vi caso, e não procurei com uma rodada em
série para comparar.
