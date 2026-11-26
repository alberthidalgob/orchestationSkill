Read this when a change runs the full cycle with blind tests (not the short path), or when you set or change a project's blind mode. The cycle itself is in `sdd-cycle.md`.

# Blind tests

Status: alpha. Blind mode `instructed` is the default; `enforced` is pending (see "Blind mode").

## Principle 2: blind tests

- **The test session** writes the tests reading only the behavior documentation: `proposal.md`, the specs, `contracts/` and the project documents that describe what the system does. It does not read `design.md` or `tasks.md`, because they describe the how: the tests would end up tied to internal decisions, and both sides would share the same design errors. It never sees the code.
- **The code session** writes the code reading the documentation. It sees no project test, neither the change's tests nor the existing ones, and it writes no tests.
- **The sub-orchestrator** is the only one who sees both sides. It has the tests run against the code by a verify session, and analyzes each failure.

How blind each session is depends on the project's blind mode (see "Blind mode" below).

This way the code and the tests are two independent readings of the same documentation. When they do not match, the failure can be in the code, in the test or in the documentation.

Blind tests do not catch a wrong spec: if it asks for something incorrect, both sessions follow it equally well and the tests pass. That is why the user approves the spec.

## Blind mode

Each project sets how blind its sessions are, in the `blind` field of the sub's `.orchestrator.json`:

| Mode | What it means | Status |
|------|---------------|--------|
| `instructed` | Blind by instruction, by branch and by audit (below). The other side may be on disk, but the session is told what it may read, never receives the other side's branch, and the sub checks afterwards what it read. | **Default in the alpha** |
| `enforced` | The other side is not on disk at all: Orca creates each blind worktree already filtered with `git sparse-checkout`. | Pending: the sub prepares each worktree itself (`roles/sub.md`, step 4), so it could apply the filter there; until it does, no session is filtered |
| `off` | No blind tests: the project's own way of working (for example, TDD, where the implementer writes the tests). | For projects where the user resolved a rules conflict this way |

`off` is also the standard answer to a conflict with the cycle, such as a project that requires TDD: the user can choose it for that project (`project-onboarding.md`).

## What each blind session gets (`instructed` mode)

- **Test session:** a worktree from the change branch. Its task specification lists exactly what it may read: the behavior documents of the project, `proposal.md`, the specs, `contracts/` and the test infrastructure (configuration, fixtures, sample files). It must not open `design.md`, `tasks.md` or any code file.
- **Code session:** a worktree from the change branch, which holds no blind tests. Its specification forbids opening the project's test paths and test documents (the `tests` block of the sub's `.orchestrator.json`). **Mixed documents reach it inside its task specification:** the sub puts the view (only the behavior sections, extracted by `scripts/view.sh`, `project-onboarding.md`) in the specification file, so the session never needs the original.
- **Audit:** when a blind session finishes, the sub reads its transcript (`orca.sh "{your folder}" orchestration worker-read --dispatch "<id>" --source transcript`) and checks which files it opened. If it opened something forbidden, record a known issue, discard that session's work for the task and redo it with a new session. The audit is what makes `instructed` trustworthy until `enforced` exists.

The sub decides what each side must not see during project onboarding (`project-onboarding.md`), and records it in the `tests` block of its `.orchestrator.json`.
