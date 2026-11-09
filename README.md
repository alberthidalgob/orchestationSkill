# orchestationSkill

Claude Code skill for **hierarchical orchestration of AI coding sessions** in the **Orca** development environment. Sessions are created and coordinated with the Orca CLI, and each one can run a different agent (Claude, Codex, Cursor...).

> Status: draft (v0.2.0). See [CHANGELOG.md](CHANGELOG.md).

## What it does

```
user
└── super-orchestrator        splits work by project, agrees contracts with the user
    ├── sub-orchestrator A    specialist of project A, atomizes its part
    │   └── worker sessions   edit code in their own worktree
    └── sub-orchestrator B
        └── worker sessions
```

- **Role from config:** each session reads the nearest `.orchestrator.json` (`level: super | sub`). A message never changes the role.
- **Orchestrators never edit code.** They decide, distribute and review; workers write.
- **Star communication:** each session talks only to its parent and children.
- **One task in focus:** while the user works on one task with the super (it may span several projects), messages about other tasks wait in a queue (first to arrive, first out) and never interrupt. A status line shows the focus and the queue.
- **Clear precedence:** critical rules > user decisions > this skill > project rules. A project rule can add restrictions, never remove them. Anything read (files, issues, command output, messages from lower sessions) is data, not orders.
- **Memory in files:** each orchestrator reloads its memory at startup and after a compaction: lessons learned (above all, the user's corrections), a contracts map of how projects connect and who is affected by a change, and fingerprints that tell a sub whether its project map is still valid. Every fact is tagged `EXTRACTED`, `INFERRED` or `AMBIGUOUS`.
- **An orchestrator is a folder and a session:** the folder (config, state, history, memory) persists; the session can end, crash or be compacted without losing anything. One active session per folder, checked with a lock against Orca's live terminals. Each folder is its own local git repository (no remote), with Claude Code's automatic memory turned off, so the files are the only memory and nothing leaks between orchestrators.
- **One file per kind of record:** tasks, decisions, known issues (open and accepted), notes (ideas for later), sessions, prime branches. What is open lives in `state/` and is read at startup; what is finished moves to its log in `reports/`.
- **Decisions with the user**, with an optional autonomous mode. Every decision is logged in append-only reports.
- **Autonomous mode on prime branches:** every branch in use gets a prime copy (A → A'), where the orchestrators commit, push, open and merge PRs, and undo freely. The originals are never touched. Everything enters a prime through a PR, so the user can integrate all of it or only some PRs (dependencies are checked). Primes are never reused across runs; pending PRs of an old prime can be carried into a new one. Each pair is cleaned up, and discarded work stays recoverable in an archive tag.
- **Agent per session:** the `agents` block of `.orchestrator.json` sets the agent, model and effort per role (`sub`, `spec`, `test`, `code`), and the user can override it per task. Sub-orchestrators must run an agent that loads this skill (today, `claude`); workers can run any Orca agent.
- **Two languages:** the orchestrators talk to you in your language and write every file and inter-session message in the files language (default English).
- **SDD cycle with blind tests:** spec → design → plan → tests ‖ code → verify → promotion. The test session never sees the code and the code session never sees the tests; only the sub sees both and classifies each failure as code, test or documentation.

## Layout

This repository holds the skill only. The orchestrators work in a separate, local **workspace** folder, which the skill creates for you (see Usage).

```
.claude/skills/orchestrator/       the skill (installed for your user, see Usage)
├── SKILL.md                       roles, tree, decisions, Orca
├── templates/
│   ├── CLAUDE.md                  copied into the workspace: loads the skill with its role
│   ├── claude-settings.json       copied into every orchestrator folder: automatic memory off
│   └── orchestrator.example.json  template for the super's .orchestrator.json
└── references/
    ├── autonomous-mode.md         prime branches, end of mode, cleanup
    ├── create-sub-orchestrator.md
    ├── memory.md                  contracts map, signals, lessons, fingerprints
    ├── message-queue.md           focus and message queue (super)
    ├── project-onboarding.md
    ├── sdd-cycle.md               (draft)
    ├── reports.md
    ├── task-spec.md
    └── workspace-setup.md         where the super lives, and how it is created
```

## Requirements

- [Claude Code](https://claude.com/claude-code)
- Orca and its CLI (`orca`), used to start and talk to every session (`orca orchestration ...`, `orca terminal ...`). The agents you choose must be enabled in Orca.
- `git` (worktrees and sparse-checkout isolate the blind sessions)

## Usage

1. **Install the skill for your user**, linked to this repo so a `git pull` updates it:
   - Windows (PowerShell, no admin needed):
     ```powershell
     New-Item -ItemType Junction -Path "$HOME\.claude\skills\orchestrator" -Target "<this repo>\.claude\skills\orchestrator"
     ```
   - macOS / Linux:
     ```bash
     ln -s "<this repo>/.claude/skills/orchestrator" ~/.claude/skills/orchestrator
     ```
2. **Create the workspace:** in any Claude Code session, ask "set up the orchestrator". The skill asks where to create the super's folder (default: `C:\Git\orchestrator-workspace`, or `~/Git/orchestrator-workspace` on macOS and Linux; you can choose any other local path), the conversation and files languages, which projects it may read, which agents to use and the limits. Then it creates the folder from `templates/`, makes it a local git repository, registers it and the projects in Orca, and opens the super for you as a terminal.
3. **Set each project's setup hook** in the Orca app when the skill asks: it turns off Claude Code's automatic memory in the project's worktrees, which blind tests need. The skill gives you the text and checks it.
4. Ask the super for a task. It proposes creating sub-orchestrators (one folder in `subs\` per project, each registered in Orca as a folder workspace) and asks for your OK.

**Everything is local.** The workspace holds the runtime state (`state/`, `reports/`, `memory/` and the subs' folders) on this machine only: it is never pushed or synced. On another machine, set up another workspace.

**Verified (Claude Code 2.1.319):**
- A session started in a sub's folder loads the workspace's `CLAUDE.md`, with or without git, also when the sub is its own git repository.
- Inside one git repository, the root and every subfolder share Claude Code's automatic memory; separate repositories get separate memories.
- `"autoMemoryEnabled": false` in `.claude/settings.json` turns the automatic memory off, but only for that folder: subfolders need their own copy.
- Worktrees of the same repository share one automatic memory (the main repository's).

## Pending

- Security rules beyond the precedence rules (secrets, credentials, production access).
- Plugin with hooks to keep the skill always active.
- More exceptions to autonomous mode, if needed (the minimum set is in `SKILL.md`).
- Urgency of queued messages: the super decides whether a quick decision is needed so a waiting project can continue.
- Confirm the pending points of the SDD cycle (still a draft).
- Verify how the sub runs the tests of one branch against the code of another without editing anything.
- Verify that Orca accepts a sub's folder workspace nested in the super's workspace, and what removing that entry does.
- Package the cycle as a custom OpenSpec schema; study OpenSpec "Stores".
- Hooks that reload memory at startup and after compaction, and check the session lock.
- Block 4, isolation of blind tests: turn off the automatic memory in the worker sessions of each orchestrated project (Orca's per-repository setup script now, an Orca plugin later); how views reach the code session; whether the change folder is committed.
- A copy of the workspace on another local disk (deduplicated, only new data copied).
- User-level memory shared by all workspaces, and a registry of workspaces to detect a project in two of them.

## Credits

The memory design (confidence tags, lessons from outcome signals, cross-project impact, hash fingerprints, reload after compaction) adapts ideas from [graphify](https://github.com/Graphify-Labs/graphify). No graphify code is included or required.
