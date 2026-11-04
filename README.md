# orchestationSkill

Claude Code skill for **hierarchical orchestration of Claude Code sessions**, coordinated through the Orca CLI.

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
- **Decisions with the user**, with an optional autonomous mode. Every decision is logged in append-only reports.
- **SDD cycle with blind tests:** spec → design → plan → tests ‖ code → verify → promotion. The test session never sees the code and the code session never sees the tests; only the sub sees both and classifies each failure as code, test or documentation.

## Layout

```
CLAUDE.md                          loads the skill with the role from .orchestrator.json
.orchestrator.example.json         template for the super's config
.claude/skills/orchestrator/
├── SKILL.md                       roles, tree, decisions, Orca
└── references/
    ├── create-sub-orchestrator.md
    ├── project-onboarding.md
    ├── sdd-cycle.md               (draft)
    ├── reports.md
    └── task-spec.md
```

## Requirements

- [Claude Code](https://claude.com/claude-code)
- Orca CLI (`orca`), used to start and talk to worker sessions (`orca orchestration ...`, `orca terminal ...`)
- `git` (worktrees and sparse-checkout isolate the blind sessions)

## Usage

1. Clone this repo; it becomes the super-orchestrator's folder.
2. Copy `.orchestrator.example.json` to `.orchestrator.json` and list the projects the super may read.
3. Open Claude Code in this folder. `CLAUDE.md` makes it load the `orchestrator` skill as `super`.
4. Ask for a task. The super proposes creating sub-orchestrators (one per project) and asks for your OK.

Runtime state (`reports/`, `views/`, `.orchestrator/`) and your local `.orchestrator.json` are git-ignored.

## Pending

- Security rules.
- Plugin with hooks to keep the skill always active.
- Exceptions to autonomous mode.
- Confirm the pending points of the SDD cycle (still a draft).
- Verify how the sub runs the tests of one branch against the code of another without editing anything.
- Verify whether `orca orchestration worker-start --worktree path:<folder>` needs the folder registered as an Orca workspace first.
- Package the cycle as a custom OpenSpec schema; study OpenSpec "Stores".
