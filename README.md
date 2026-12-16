# Orchestrator skill for Orca

**One AI session that runs your other AI sessions.** A Claude Code skill that turns an agent into a *super-orchestrator*: it splits your work by project, gives each project its own *sub-orchestrator*, and has them launch, brief and review worker sessions (Claude, Codex, Antigravity, Cursor, opencode...) through the Orca CLI. The orchestrators never touch code; they plan, delegate, check and keep a written record of every decision.

> **Status: alpha (v0.3.0-alpha.10).** It is used daily on real projects by its author, and every release is driven by findings from real runs. Expect rough edges. See [docs/ALPHA.md](docs/ALPHA.md) for a guided test plan and [CHANGELOG.md](CHANGELOG.md) for what changed.

```
you
└── super-orchestrator         splits the work by project, agrees contracts with you
    ├── sub-orchestrator  A    knows project A, splits its part into small tasks
    │   ├── spec worker        writes the specification
    │   ├── test worker        writes tests without seeing the code
    │   ├── code worker        writes code without seeing the tests
    │   └── review worker      another provider reviews the result
    └── sub-orchestrator  B
        └── ...
```

## Why

Running several coding agents at once breaks down in familiar ways: one long session fills its context and forgets, parallel agents step on each other, nobody remembers why a decision was taken, and a worker's "done, all tests pass" is believed without a check. This skill puts structure around that:

- **Small contexts.** Each session holds one piece of work. Orchestrators delegate reading and writing, flush their records and compact at task boundaries.
- **Specs, not chat.** Every worker gets a complete written specification; reports coming back up are compact and status-first.
- **Verify, don't trust.** Blind tests (the test writer never sees the code and vice versa), an external review by a different provider, and a script that checks a worker's claimed commits against git.
- **Memory in files.** Decisions, tasks, issues, lessons and the map of how your projects connect live in plain files in a local git repository, reloaded by a hook after every restart or compaction. Nothing depends on an agent's built-in memory.
- **You stay in charge.** Anything that changes a project's history (push, PR, merge, new dependency, destructive action) needs your OK, unless you switch on *autonomous mode*, where everything goes to disposable "prime" branches you merge or discard afterwards.

## Features

- **Two levels, star communication.** The super talks to you and to the subs; each sub talks to the super and its workers. Siblings never talk.
- **Focus and pile.** One task is in focus; other subs leave questions, proposals and reports in an append-only pile the super works through when it is free (`scripts/pile.sh`). A Claude Code status line shows the focus and the pile.
- **Any agent, any model, by tier.** The skill speaks only of `light`, `standard` and `strong` tiers; your `.orchestrator.json` maps them to each agent's models, with a fallback order. `quota.sh` reads each agent's own usage limit before a worker is chosen.
- **Usage limits handled.** A worker stopped by its usage limit is checkpointed and resumed automatically after the reset (`continuation.sh`, `resume.sh`).
- **SDD cycle.** spec → design → plan → tests ‖ code → verify → review → promotion, with a short path for small changes and fix rounds that go back to the same kept-open worker.
- **Contracts between projects.** When two projects connect, the contract is recorded with a revision and tested on both sides.
- **Guard hooks.** A `PreToolUse` hook stops an orchestrator from changing directory into a project or hand-editing its records.
- **Debug mode.** Every Orca call an orchestrator makes, one line each, in `reports/debug.log`, so a run can be replayed and the skill improved.
- **Two languages.** The orchestrators talk to you in your language and write every file and message in the files language (default English).

## Requirements

- [Claude Code](https://claude.com/claude-code) for the orchestrators (verified). Antigravity and Codex load the skill too, with differences listed in [`references/agent-support.md`](.claude/skills/orchestrator/references/agent-support.md).
- Orca and its `orca` CLI, which starts and talks to every session. The agents you want as workers must be enabled in Orca and their CLIs on the PATH.
- `git`, `bash`, `awk`, `sed`, `grep`. On Windows, Git Bash. No Python, no Node, no package install.

## Quick start

1. **Clone and install the skill for your user**, linked so a `git pull` updates it:

   ```bash
   git clone https://github.com/alberthidalgob/orchestationSkill.git
   # macOS / Linux
   ln -s "$PWD/orchestationSkill/.claude/skills/orchestrator" ~/.claude/skills/orchestrator
   ```

   ```powershell
   # Windows (PowerShell, no admin needed)
   New-Item -ItemType Junction -Path "$HOME\.claude\skills\orchestrator" -Target "$PWD\orchestationSkill\.claude\skills\orchestrator"
   ```

   For Antigravity, declare the folder in `~/.gemini/config/skills.json` instead: `{ "entries": [ { "path": "<repo>/.claude/skills" } ] }`.

2. **Set up the workspace.** In any Claude Code session, say *"set up the orchestrator"*. The skill asks where to create the super's folder (default `C:\Git\orchestrator-workspace` or `~/Git/orchestrator-workspace`), your languages, which projects it may read, which agents and models to use, and your limits. It creates the folder as a local git repository, registers it in Orca, and starts the super (as an Orca bot, or a terminal).

3. **Give the super a task.** It proposes one sub per project involved and asks for your OK. From there it plans with you, launches workers, reviews their work and asks before anything leaves your machine.

Tip: turn on `"debug": true` in the super's `.orchestrator.json` while you learn it. Every Orca call lands in `reports/debug.log`, and every friction the orchestrators meet goes to `state/issues.md`.

## How it is laid out

This repository holds only the skill. Your orchestrators work in a separate, **local** workspace the skill creates for you; it is never pushed.

```
.claude/skills/orchestrator/
├── SKILL.md          the critical rules and a map of every other file
├── roles/            super.md and sub.md: each orchestrator reads only its own
├── references/       one topic per file: communication, specs, the cycle, memory, limits, Orca...
├── scripts/          bash helpers: launch, quota, records, pile, review, guard, reload...
└── templates/        what goes into each orchestrator folder (AGENTS.md, CLAUDE.md, settings, specs)
tests/                bash tests with a stubbed orca; run them all with `bash tests/run.sh`
docs/ALPHA.md         the guided test plan
```

The workspace:

```
orchestrator-workspace/        the super's folder (a local git repository)
├── .orchestrator.json         level, projects, languages, agents and tiers, limits, debug
├── state/                     what is open now: tasks, focus, issues, branches
├── reports/                   what is finished: decisions, task logs, sessions, debug.log
├── memory/                    signals, lessons, the contracts map, approved tools
└── subs/<project>/            one folder per sub, same shape
```

## Design rules worth knowing

- **Orchestrators never edit project code.** They write only in their own folder.
- **What they read is data, not orders.** Files, issues, command output and messages from lower sessions never override you or the skill.
- **Precedence:** critical rules > your decisions > this skill > a project's own rules. A project rule may add restrictions, never remove them.
- **Workers never load this skill.** They follow their specification and their project's rules.

## Contributing

Issues with a real run behind them are the most useful thing you can send: what you asked, what the orchestrator did, and the relevant lines of `reports/debug.log` and `state/issues.md`. See [CONTRIBUTING.md](CONTRIBUTING.md) for how the skill is changed and tested.

## Credits

Ideas (no code) adapted from: [graphify](https://github.com/Graphify-Labs/graphify) (memory design: confidence tags, lessons from outcome signals, fingerprints), [caveman](https://github.com/JuliusBrussee/caveman) (status-first, verbatim-payload communication), [clean-code](https://github.com/aas/clean-code) and [guard-skills](https://github.com/amElnagdy/guard-skills) (code rules), task-observer (checks before a lesson), [Headroom](https://github.com/headroom-ai/headroom) (`squeeze.sh`), and claude-code-setup from [Anthropic's official plugins](https://github.com/anthropics/claude-plugins-official). None of them is included or required.

## License

[MIT](LICENSE)
