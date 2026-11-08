# orchestationSkill

Claude Code skill for **hierarchical orchestration of AI coding sessions** in the **Orca** development environment. Sessions are created and coordinated with the Orca CLI, and each one can run a different agent (Claude, Codex, Cursor...).

> Status: draft (v0.1.0).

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
- **Decisions with the user**, with an optional autonomous mode. Every decision is logged in append-only reports.
- **Autonomous mode on prime branches:** every branch in use gets a prime copy (A → A'), where the orchestrators commit, push, open and merge PRs, and undo freely. The originals are never touched. Everything enters a prime through a PR, so the user can integrate all of it or only some PRs (dependencies are checked). Primes are never reused across runs; pending PRs of an old prime can be carried into a new one. Each pair is cleaned up, and discarded work stays recoverable in an archive tag.
- **Agent per session:** the `agents` block of `.orchestrator.json` sets the agent, model and effort per role (`sub`, `spec`, `test`, `code`), and the user can override it per task. Sub-orchestrators must run an agent that loads this skill (today, `claude`); workers can run any Orca agent.
- **SDD cycle with blind tests:** spec → design → plan → tests ‖ code → verify → promotion. The test session never sees the code and the code session never sees the tests; only the sub sees both and classifies each failure as code, test or documentation.

## Layout

This repository holds the skill only. The orchestrators work in a separate **workspace** folder, created from `workspace-template/`.

```
workspace-template/                copy it to create a workspace
├── CLAUDE.md                      loads the skill with the role from .orchestrator.json
└── .orchestrator.example.json     template for the super's config
.claude/skills/orchestrator/       the skill (installed for your user, see Usage)
├── SKILL.md                       roles, tree, decisions, Orca
└── references/
    ├── autonomous-mode.md         prime branches, end of mode, cleanup
    ├── create-sub-orchestrator.md
    ├── memory.md                  contracts map, signals, lessons, fingerprints
    ├── message-queue.md           focus and message queue (super)
    ├── project-onboarding.md
    ├── sdd-cycle.md               (draft)
    ├── reports.md
    └── task-spec.md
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
2. **Create the workspace** anywhere outside this repo, for example `C:\Git\orchestrator-workspace\`: copy the contents of `workspace-template/`, rename `.orchestrator.example.json` to `.orchestrator.json`, list the projects the super may read, and set the agents per role.
3. **Register the workspace in Orca:** `orca repo add --path <workspace> --kind folder` (or `--kind git` if you make it a git repository).
4. **Open Claude Code in the workspace** from Orca. `CLAUDE.md` makes it load the `orchestrator` skill as `super`.
5. Ask for a task. The super proposes creating sub-orchestrators (one subfolder of the workspace per project, each registered in Orca as a folder workspace) and asks for your OK.

The workspace holds the runtime state: `reports/`, `memory/`, `views/` and the subs' folders. Whether you version it in git is up to you; if you do, keep it private, because it names your projects and their contracts.

**Verified:** a session started in a subfolder of the workspace (a sub) loads the workspace's `CLAUDE.md`, with or without git, and the user-level skill.

## Pending

- Security rules beyond the precedence rules (secrets, credentials, production access).
- Plugin with hooks to keep the skill always active.
- More exceptions to autonomous mode, if needed (the minimum set is in `SKILL.md`).
- Urgency of queued messages: the super decides whether a quick decision is needed so a waiting project can continue.
- Confirm the pending points of the SDD cycle (still a draft).
- Verify how the sub runs the tests of one branch against the code of another without editing anything.
- Verify that Orca accepts a sub's folder workspace nested in the super's workspace, and what removing that entry does.
- Package the cycle as a custom OpenSpec schema; study OpenSpec "Stores".
- Hooks that reload memory at startup and after compaction.

## Credits

The memory design (confidence tags, lessons from outcome signals, cross-project impact, hash fingerprints, reload after compaction) adapts ideas from [graphify](https://github.com/Graphify-Labs/graphify). No graphify code is included or required.
