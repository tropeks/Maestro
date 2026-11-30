# Getting started

From nothing to your first accepted task, on a machine with nothing but Claude Code. Works for a
code project and for a service that is not code (a report, a document, a spreadsheet). *Português:
[PRIMEIROS-PASSOS.md](PRIMEIROS-PASSOS.md). The CLI talks in Portuguese.*

## 1. Install

Dependencies: `git`, `bash`, `jq`, `flock`, `gawk` and [Bun](https://bun.sh), plus Claude Code.

```bash
git clone https://github.com/tropeks/Maestro maestro   # any folder works
ln -s "$PWD/maestro/bin/maestro" ~/.local/bin/maestro   # the CLI on your PATH
claude   # inside Claude Code:
# /plugin marketplace add /path/to/maestro   (the folder you cloned into)
# /plugin install maestro@maestro
```

Check with `maestro doctor`: it says what is missing and how to fix it.

## 2. `maestro init`

Inside the project directory:

```bash
cd ~/work/monthly-report
maestro init
```

It asks two things only, and Enter takes the default:

- **project type** (`tipo do projeto`): `codigo` (code, the default) or `servico` (service);
- **project name** (`nome do projeto`): the directory name unless you type another.

It creates, never overwriting anything that already exists:

- `~/.maestro/config.yaml` (this machine's settings, plus `logs/` and `sessions/`);
- `.maestro/INTENT.md`, the project's direction: six sections (Problem, Audience, Result,
  Priorities, Limits, Out of scope) with template text that `maestro intent --check` accepts.

Replace the template with your own and bump the version with `maestro intent --bump`. Running
`maestro init` again is safe: what exists stays as it is. Without questions:
`maestro init --tipo servico --nome "Report"`.

## 3. Your first task

In the Claude Code conversation, ask for the task as usual. Maestro routes it: it picks the
workflow and the cheapest model that can handle it, and records the decision. To launch the task
in a headless manager with a clean context and get control back right away:

```bash
maestro run "write the November report from data/november.csv"
maestro run --status          # fila | rodando | ok | falhou | estourou
maestro run --relatorio <id>  # the run's report, up to 20 lines
```

In the conversation, `/tarefa <description>` does the same. Per-task instructions, the token
ceiling and what a run inherits from the machine (including `--sem-claude-usuario`):
[RUN.md](RUN.md) (pt-BR).

## 4. See the retro

```bash
maestro retro            # last 14 days: decisions, outcomes, cost per accepted task
maestro retro --days 30
```

In the conversation, `/maestro:retro` reads the same report and proposes concrete changes.

## 5. Turn it off

```bash
MAESTRO_OFF=1 claude
```

With `MAESTRO_OFF=1` every hook exits on its first line: Claude Code runs as if Maestro were not
installed. To remove it for good: `/plugin uninstall maestro@maestro`. When something breaks,
Maestro degrades to the manual flow; it never blocks your work.
