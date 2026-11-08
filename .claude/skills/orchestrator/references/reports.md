# Reports

Every decision goes into the reports, whoever makes it. Each orchestrator keeps its own reports folder, named in the `reports` field of its `.orchestrator.json`.

## Rules

- Each orchestrator writes only in its own reports folder. The super can read the subs' reports, but it does not edit them.
- Worker sessions do not write reports. They report to their sub, and the sub records it.
- Entries are append-only: past entries are never edited. To correct one, add a new entry that overrides it.
- Write at the moment of the decision, not at the end.
- Everyone uses the same task ID: the super, the subs and the change folder `.orchestrator/<id>/`.

## Task ID

Format: `YYYY-MM-DD-short-name`, in kebab-case.

- The super creates it when it receives the request. If the ID already exists, add `-2`, `-3`...
- If the user gives a sub a task that affects only its project, the sub creates the ID and tells the super, which adds it to its index.

## Layout

```
<super folder>\reports\
├── index.md           one line per task: ID, title, projects, status
├── decisions.md       one line per decision, linking to its task
├── sessions.md        sessions that are open now
├── focus.md           project in focus (see message-queue.md)
├── queue.md           messages waiting for their project to get the focus
└── tasks\<id>\
    ├── task.md        literal request, split by project, contract, status and history
    ├── decisions.md   full decisions of the task
    └── closing.md     final result, summary from each sub, pending items

<sub folder>\reports\
├── index.md
├── decisions.md
├── sessions.md
├── branches.md          prime branches of autonomous mode (autonomous-mode.md)
└── tasks\<id>\                 same ID as in the super
    ├── task.md          specification received, atomic plan, sessions launched
    ├── decisions.md
    ├── verification.md  one section per atomic task and round
    └── closing.md       what is reported to the super
```

## Decision entry

In `tasks\<id>\decisions.md`:

```markdown
### D-007 · 2026-10-26 14:32 · <short title>
- Decided by: user | super in autonomous mode | sub in autonomous mode | sub (within its margin)
- Context: what was happening and who raised it
- Decision:
- Reason:
- Discarded alternatives: each one with its reason
- Affects: projects, sessions, documents
- Reversible: yes / no
- Overrides: D-003 (only if it corrects an earlier entry)
```

In the top-level `decisions.md`, one line per decision:

```markdown
- D-007 · 2026-10-26 14:32 · <task ID> · <short title> · <decided by>
```

Numbering: each orchestrator keeps its own D-NNN series. To cite another orchestrator's decision, put its name first: `<sub name> D-014`.

## Task status

`task.md` records the status and its history, each change with date and time: open, in progress, blocked, closed or cancelled.

## Verification

In the sub's `tasks\<id>\verification.md`, one section per atomic task and round:

```markdown
## T-03 · round 2 · 2026-10-26 16:10
- Groups: <groups run>
- Result: <passed> pass, <failed> fail
- Failures: requirement R, scenario S · code | test | documentation · reported to <session>
- Review: scenarios without a test, what the tests cannot see
```

The code session and the test session never read this file.

## Sessions

`sessions.md` lists the sessions that are open now:

```markdown
| Handle | Project | Worktree | Role | Agent | Status | Since |
```

- Role: sub, spec, test or code.
- Agent: the agent, and the model and effort if set (for example `codex`, or `claude · <model id> · high`).
- Status: active, idle or blocked.

Together with the super's `focus.md` and `queue.md` and the sub's `branches.md`, it is one of the only report files updated in place instead of appended: when a session closes, its row is removed. Opening and closing a session are decisions, so their history stays in `decisions.md`.

## Autonomous mode

When the user ends autonomous mode, the super gives them the list of decisions made in that mode, so they can review them, and every pair original → prime branch to decide on (`autonomous-mode.md`).
