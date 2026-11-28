<!-- maestro-intent v1
version: 7
ts: 2026-11-28T09:36:35-03:00
head: 5ab2636b70b9007fed2882f139ff9b5baac8c86d
author_session: desconhecido
hash: 9b1fb7c6
-->
# Direção — Maestro

## Problema

- O roteador do ferramental é o humano: 4–5 fontes de skills concorrentes exigem invocação manual a cada tarefa, e o uso real é pelo telefone via RC, onde digitar comando é o maior atrito (PROJECT_BRIEF §1).
- O modelo principal tende a fazer tudo sozinho no contexto mais caro da sessão: um bugfix de uma linha consome o mesmo raciocínio premium que uma decisão de arquitetura (README "The problem"; ADR-004).
- Cada tarefa custava 1–2 intervenções de roteamento que deveriam ser automáticas — "faz via subagentes", lembrar do plano, lembrar de QA e review (PROJECT_BRIEF §1).
- Sessão nova re-varre o repo do zero: não havia estado situacional herdável entre sessões (README "Situational awareness"; EPICS E8).
- O Maestro só servia ao desenvolvimento e à máquina do Capitão: instalar fora da fábrica Vulcan (sem Ponte, herdr, Spock) e usar para trabalho que não é código, como automatizar serviço de consultoria, não tinha caminho (decisão do Capitão, 2026-11-28).
- A direção do projeto vivia só na cabeça do Capitão, sem versão — um plano aprovado contra uma direção já mudada seguia como se nada tivesse mudado (EPICS E22).
- O sistema registrava a APOSTA (agentes declarados, ordem, recibo `exit=0`) e a tratava como execução: nenhum hook via o disparo real de um subagente, e `maestro evidence --record -- true` produzia recibo válido sem provar nada (ADR-010; EPICS E23).

## Público

- Dono de instância: qualquer pessoa que instala o Maestro na própria máquina e conta Claude, para desenvolvimento ou para qualquer serviço (relatório, documento, planilha, rotina de consultoria). Cada instância tem um dono só. Primeiro caso fora do Capitão: o irmão dele, consultor, na instância dele (decisão do Capitão, 2026-11-28).
- Romulo, o Capitão: dono do projeto e da direção; a fábrica Vulcan é um perfil opcional da instância dele (PROJECT_BRIEF §2).
- Acompanha sessões pelo telefone com RC ativado: os gates humanos (plano, ship) e o report ao Legatus existem para esse modo de uso (PROJECT_BRIEF §2; EPICS E21).
- Sem personas secundárias na v1; single-user "para sempre na v1", e multi-usuário é assunto de fase 2 (PROJECT_BRIEF §2; ADR-005; ADR-006).
- NÃO é para equipes nem multi-tenant: duas pessoas são duas instâncias, nunca uma instância compartilhada (ADR-006).
- NÃO é para a IA decidir gate estrutural, injeção ou kill-switch — esses são do humano ou do hook determinístico; à IA cabe interpretar intenção → workflow/modo/modelo (PROJECT_BRIEF "AI Opportunity Map"; ADR-002).
- O repo é público sob MIT e a instalação limpa é compromisso: funciona sem nada da fábrica Vulcan (decisão do Capitão, 2026-11-28); substitui a decisão de 2026-09-10 que excluía adotante externo.

## Resultado

- Override manual de roteamento cai de ~100% para <20%; comandos de skill digitados por sessão vão de vários para 0–1; zero correção manual do modo/modelo escolhido (PROJECT_BRIEF §9, meta de 3 meses).
- Medido de fato: retro de 14 dias com 113 decisões e 10% de override elegeu a promoção warn→block (CHANGELOG v1.3.0); 133 decisões e 13% confirmaram a promoção com E2E ao vivo em modo block (CHANGELOG v1.6.0).
- Acurácia de roteamento em eval cego: de 73% (11/15, melhor juiz, rodada 2) para 100% (15/15, dois juízes, rodada 6) — melhor de seis rodadas contra os MESMOS 15 casos, com sobreajuste declarado como ressalva (README "The problem"; `docs/ROUTING_EVAL.md`). O número de CAMPO, medido em 479 decisões reais, é outra métrica e tem ressalva própria: a definição de "sessão suja" do instrumento (C) depende de um termo que a faz variar de 11% a 81%, e só fecha com o evento `route_fix` da ordem 030 (ordem 031, 2026-09-19).
- Delegação deixa de ser palavra e vira funil observável — `maestro delegation` mostra `started` real, não apenas `--agents` declarado (EPICS E23/S-2301).
- `maestro verify --check` recusa quando falta recibo válido na área declarada (EPICS E23/S-2302).
- `stable` só se move com CI verde: nenhuma máquina recebe commit que a CI não provou (EPICS E23/S-2303).
- Toda ordem cita a versão do INTENT que a autorizou, e mudar a direção marca as ordens vivas para revisão de plano (EPICS E22).
- O descarte aparece: janela madura sem nenhum `killed` é sintoma, não virtude (EPICS E25/S-2501; CHANGELOG v1.15.0).
- Gatilho da Fase 2: ela abre quando o dogfood medir override <20% numa janela de 30 dias com ≥100 decisões. O gatilho é esse número, não uma data (decisão do Capitão, 2026-09-10; fecha a lacuna de PROJECT_BRIEF §9 × EPICS "Roadmap Fase 2"). **DISPARADO em 2026-09-19: 0,2% de override (1 não-roteável) em 481 decisões na janela de 30 dias, 16 projetos** — e **CUMPRIDO-E-ENCERRADO em 2026-09-22**: o gatilho era o desfecho prometido, ele foi medido, e com ele o bullet fecha. O gatilho abriu a Fase 2, e a Fase 2 NÃO é do v1 (decisão do Capitão `01M325G8FJKQ4AW1HAXMBD8AWE`, 2026-09-22; ver "Fora de escopo"). Nada aqui espera número novo.

### CUMPRIDO — 2026-09-19 (v4)

O Maestro v1 encerra aqui. Cada bullet acima, com o número que o fecha e onde ele foi
medido. Nada de estimativa: tudo sai do log real, da suíte ou do próprio CLI.

| bullet | número | onde |
|---|---|---|
| override <20% | **0%** roteável · 479 decisões / 14d | `maestro retro` |
| skill/sessão 0–1 | **1** comando / 48 sessões | `maestro retro` |
| zero correção manual de modo/modelo | sensor `route_fix` **existe** (ordem 030) | `hooks/user-prompt-submit.sh` |
| retro elegeu warn→block | aplicado, `gate.mode: block` | `maestro retro` |
| eval cego 73% → 100% | 100% prescrito (r6) · campo com ressalva (ordem 031) | `docs/ROUTING_EVAL.md` |
| funil com `started` real | planned 153 · **started 255** | `maestro delegation --all` |
| `verify --check` recusa sem recibo | área tocada → **rc=1** | `maestro verify --check` |
| `stable` só com CI verde | `stable` = commit do diagrama, job "aprovar" success | `.github/workflows/ci.yml` |
| ordens citam versão do INTENT | **27/27** | `maestro order --list` |
| `killed` na janela | **3** em 14d | `maestro retro` |
| gatilho da Fase 2 | **0,2% em 481 decisões / 30d — DISPARADO** | `maestro retro` |

**Dois bullets fecham por MECANISMO, não por número, e isso está dito por extenso:**

- *"zero correção manual"* era **inverificável** até a ordem 030: nenhum dos 17 tipos de
  evento registrava correção em linguagem natural. A 030 entrega o sensor; o NÚMERO vem
  quando houver janela. Encerrar com o sensor de pé e sem o número é honesto; encerrar
  declarando "zero" sem poder medir seria o oposto do que a Prioridade 4 pede.
- *"eval cego 100%"* é o melhor de seis rodadas contra os mesmos 15 casos, com
  sobreajuste declarado. O número de CAMPO existe (ordem 031) e mostrou que a definição
  do instrumento (C) varia de 11% a 81% conforme um termo — registrado, não maquiado.

**O que fica aberto, e por decisão, não por esquecimento:** a Fase 2, destravada pelo
gatilho e mantida fora do v1 como projeto próprio (decisão A do Capitão).

### Instância própria e serviço que não é código (v7, decisão do Capitão, 2026-11-28)

- Instalação limpa, numa máquina sem nada da fábrica Vulcan, chega à primeira tarefa aceita em até 30 min, medido por teste de ponta a ponta num container limpo.
- Uma tarefa de serviço que não é código (documento, planilha, relatório) é roteada para um fluxo próprio e aceita com o artefato como evidência, sem recibo de teste.
- `maestro retro` mostra o custo em tokens por tarefa aceita, inteiro, por fluxo e por modelo.
- Tarefa roda num gerente headless com contexto limpo: a conversa principal só despacha e recebe o relatório (até 20 linhas) e o artefato, nunca o transcrito do run.
- O run carrega só a instrução que a tarefa nomeia, com teto de tokens; instrução acima do teto é recusada antes de lançar, nunca truncada em silêncio.

## Prioridades

Ordem de desempate: em qualquer colisão, vence a prioridade mais alta desta lista.

1. Nunca bloquear trabalho por estar quebrado — falha de qualquer componente degrada para o fluxo manual; o gate é best-effort, não muralha (CLAUDE.md; ADR-003 emenda v1.1).
2. Custo proporcional à tarefa — delegar é a regra, direto é exceção, e cada tarefa desce ao modelo mais barato que dá conta (ADR-004; README "The problem").
3. Trilho onde o trilho alcança, honra declarada onde ele não alcança — nunca fingir mecânico o que é compliance assistido; toda válvula de escape fica escrita e visível (`--unproven`, `--intent-reviewed`, `no-stable`) (ADR-009; ADR-010; ADR-011).
4. Prova mecânica antes de declaração — decision record, funil de delegação, verificação por área e `stable` aprovada por CI substituem honra por checagem onde é viável (ADR-010; EPICS E23).
5. Contexto contido — a injeção do SessionStart tem orçamento com ratchet (≤ ~2k tokens) e não cresce sem cortar no mesmo commit; o preâmbulo é graduável por projeto (`preamble: full|standard|lean`) (ARCHITECTURE "NFRs"; EPICS E25/S-2502; CHANGELOG v1.15.2).
6. Aprender em lote, nunca em runtime — o Maestro não se autoajusta durante a sessão; calibração é telemetria → retro → diff proposto → exame → commit versionado (README "The learning loop").

## Limites

- Precedência da direção: o INTENT vence o ADR. ADR que contradiga a direção emenda o INTENT no MESMO changeset — direção e arquitetura nunca divergem em silêncio (decisão do Capitão, 2026-09-10).
- `hooks/` é bash puro: nunca invoca Bun, nunca importa `src/`; NFR <50ms por invocação (CLAUDE.md; ARCHITECTURE "NFRs").
- Kill-switch `MAESTRO_OFF=1` na primeira linha de todo hook (CLAUDE.md; ENGINEERING_SPEC "Regras canônicas").
- Logs só de metadados, vocabulário fechado: jamais prompt, jamais caminho completo de arquivo (CLAUDE.md; README "Hard boundaries").
- `agents/` é só markdown; `vendor/` é read-only, verificado contra manifesto sha256 a cada `doctor` (CLAUDE.md).
- Nenhum float em métrica de custo — só inteiros de tokens/centavos, validados pelo schema do decision record (CLAUDE.md; CHANGELOG v1.6.0).
- Nenhuma dependência de rede em runtime, exceto o fetch do auto-update (E19): timeout curto, uma vez por intervalo, falha silenciosa e registrada — silêncio nunca significa "atualizado" (CLAUDE.md; ADR-001 emenda E19).
- Telemetria cross-máquina é opt-in e viaja pelo git, como o E20 já a implementa: nunca liga sozinha, nunca carrega além de metadado. Ela emenda o "sem telemetria na v1" do PROJECT_BRIEF §4 (EPICS E20; decisão do Capitão, 2026-09-10).
- Memória em supermemory (cloud) fica ACEITA por escrito, contra o "tudo local" do PROJECT_BRIEF §7: o conflito é consciente e mora aqui, na direção, não escondido num ADR (ADR-007; decisão do Capitão, 2026-09-10).
- Distribuição é plugin local do Claude Code; marketplace e QM são fase 2, e só depois do gatilho (ADR-001; decisão do Capitão, 2026-09-10).
- Autoproteção do gate: mesmo com record válido, edições a `.claude/`, `.github/workflows/`, `hooks/`, `bin/`, `src/`, `agents/`, `config/routing-table.yaml` e `.claude-plugin/` seguem bloqueadas; `maestro consent` levanta a denylist só para DADOS (routing table, roster), nunca para a máquina (ADR-003 v1.2). Exceção nomeada e estreita dentro de `agents/`: só os dois campos de frontmatter `effort` (`baixo|alto`) e `omitClaudeMd` (`true|false`) abrem, e só por equivalência-por-remoção (o resto do diff tem de ser byte-idêntico); todo o resto de `agents/` — nome, corpo, `model`, `description`, `tools`, terceira chave — segue barrado como antes. Decisão do Capitão `01M325GBZFYMNFV9A44KJTYMSJ`, 2026-09-22.
- Single-user por instância: sem auth própria, a superfície é a da máquina e da conta Claude do dono (ADR-005).
- Ponte, herdr, Spock, diretoria e Conformador são o perfil `vulcan`: ausentes, o Maestro degrada calado para o fluxo local, nunca erra nem pede a peça.
- Sessões concorrentes na mesma máquina não corrompem a política uma da outra — cada sessão lê e escreve a sua, escopada (EPICS E26/S-2601; CHANGELOG v1.15.1).

## Fora de escopo

- **A Fase 2, inteira — e este é o registro final dela (decisão do Capitão `01M325G8FJKQ4AW1HAXMBD8AWE`, 2026-09-22).** Multi-usuário/QM e a camada MCP dinâmica `activate(domínio, projeto)` estão **destravadas pelo gatilho medido** (0,2% de override em 481 decisões, 30 dias, 16 projetos) e **não entram no v1**. Onde elas moram: **projeto próprio ou wishlist**, nunca a lista de dívida do v1 — quem reabrir isto como pendência está lendo errado. O Maestro v1 **encerrou ao fechar a ordem 039**, em 2026-09-22 (PROJECT_BRIEF §4; ADR-006; `docs/ENCERRAMENTO-v1.md`).
- Fork ou reescrita dos packs upstream (superpowers, gstack): vendorizados, customização só na camada Maestro (PROJECT_BRIEF §4; CLAUDE.md).
- Camada MCP dinâmica `activate(domínio, projeto)` — fase 2, módulo do orchestrator, atrás do mesmo gatilho, que já disparou; segue fora do v1 pela mesma decisão A (PROJECT_BRIEF §4).
- Task-observer embutido e auto-evolução de skills em runtime — o aprendizado é sempre em lote (PROJECT_BRIEF §4; README "The learning loop").
- Suporte com prazo a terceiro: issue de terceiro é insumo, não compromisso de resposta; a instalação limpa e a documentação de primeiros passos são compromisso (v7).
- Classificador de intenção dedicado em Haiku (latência + custo + infra) e roteamento por regex/keywords (é a rigidez que motivou o projeto) — ambos rejeitados (ADR-002).
- Bloquear edição direta incondicionalmente — rejeitado pelo usuário no G0 (ADR-003).
- Split de `bin/maestro` e `src/cli.ts` em núcleo + adaptadores (E24) — só depois de E23 provado em uso por ≥1 semana; refatorar antes é mover código sem evidência de fronteira (EPICS E24).
- Interceptar contatos de fim de sessão via hook Stop/SessionEnd — ~~fora do v1 (EPICS E17)~~ **dentro, por emenda v3 (2026-09-17, decisão do Capitão de 16/09):** o hook Stop já existe e está ligado desde S-2101; o gerente PERGUNTA por `director_ask` da Ponte e espera por `director_wait` no próprio turno; o hook nunca espera (`exit 0` sem stdout, NFR 50 ms); gatilho = socket presente E linha `[spock] aguardando:`. Continua fora: qualquer capacidade de o gerente mandar, e injeção acima do teto de 8000 B.
- Importar código do fork pstack ou adotar seu ethos "ship the 80%" (EPICS E25).
- Trocar o Legatus atual pelo Legatus vNext — adiado até o vNext se provar em uso (EPICS E21).
- O supervisor e os gerentes do perfil `vulcan`: vivem em repos próprios (ponte-daemon); o Maestro só garante suportar N sessões concorrentes sem se corromper (EPICS E26). No perfil `standalone` o Maestro lança o gerente headless, uma tarefa por run (v7, decisão do Capitão, 2026-11-28).
- Auditar o CONTEÚDO do INTENT: o CLI valida forma (seções, hash, versão), nunca julga o texto (EPICS E22).
