# Reports

Every decision goes into the reports, whoever makes it. Each orchestrator keeps its own `reports` folder.

`reports\` is the record of what happened, and it is append-only. What changes in place (the focus, the open sessions, the prime branches) lives in `state\`, and what the orchestrator has learned lives in `memory\` (`memory.md`). The full layout of the workspace is in `workspace-setup.md`.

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

## Open tasks and history

The list of tasks would grow forever if it were read at every session start. So it is split:
- **`state/tasks.md`** lists only the tasks that are not finished: ID, title, projects, status. Read at session start. When a task becomes `closed` or `cancelled`, and none of its prime branches is still pending a decision, remove its row.
- **`reports/index.md`** is the append-only history: one line per event of a task (created, status changed, closed), with date and time. It is read only when looking for a past task.

The task's folder in `reports/tasks/<id>/` is never moved or deleted, so every link to it keeps working.

## One file per kind

Each kind of record has its own file, always in the same place, and kinds are never mixed: a decision does not go in an issue, an idea does not go in a decision. The general rule: **what is open lives in `state/` and is read at session start; what is finished moves to its log in `reports/` and is read only when looked for.**

| Kind | What it is | Open (`state/`) | History (`reports/`) |
|------|-----------|-----------------|----------------------|
| Tasks | What was asked and its status | `tasks.md` | `index.md`, `tasks/<id>/` |
| Decisions | What was decided, by whom, why | — | `decisions.md`, `tasks/<id>/decisions.md` |
| Known issues | Problems found and not fixed now | `issues.md` | `issues-log.md` |
| Notes | Ideas and intentions for later | `notes.md` | `notes-log.md` |
| Sessions | Who is working now | `sessions.md` | in `sessions-log.md` |
| Prime branches | Autonomous mode (sub) | `branches.md` | in `decisions.md` |
| Focus and pile | What is being dealt with, and what the subs left for the super | `focus.md` (super; subs read it with `pile.sh focus`) | sub: `outbox.md`; super: `pile-log.md` (`pile.md`) |
| Lessons, contracts | What was learned | in `memory/` (`memory.md`) | `memory/signals.md` |

## Known issues

A known issue is a problem found that is not fixed now: a bug in a project, a documentation gap, a conflict between a project's rules and the cycle, a flaky test, a limitation of a tool.

`state/issues.md` has two sections:
- **Open:** found and still to be resolved.
- **Accepted:** known problems the user decided not to fix, each with its reason and the decision that accepted it. Accepting an issue is the user's decision. An accepted issue is not reported again as new, and verification does not count it as a failure of the change being made.
No other section. A resolved or discarded issue leaves `issues.md` at once and goes to `reports/issues-log.md` (below); never mark it "Resolved" inside Open, and never add a Resolved section. An issue moves from Open to Accepted only with the user's decision.

```markdown
## Open
### I-004 · <project> · <severity: low | medium | high | blocking> · <short title>
- Found: 2026-11-09 10:20, in <task ID>, by <session or orchestrator>
- What: <the problem, and how to reproduce or see it>
- Related: <requirement, document, test group, decision>

## Accepted
### I-002 · <project> · low · <short title>
- What: ...
- Accepted: D-011 · <reason>
```

When an issue is resolved or discarded, move it to `reports/issues-log.md` with its outcome and date (resolved in <task ID>, or discarded with the reason). **An issue is resolved only by evidence that the thing works:** a real run and its result, cited in the entry. Reading a configuration is not evidence (in the alpha, two issues were closed on a setting that never worked). A sub's issues are about its project; the super keeps those between projects (for example, a contract problem). Each orchestrator numbers its own `I-NNN`.

## Notes

A note is an idea or an intention for later, not a decision and not a problem: "in the future I would like to take this approach, but not yet". When the user says something like that, record it at once as a note.

- A note about one project goes to that project's sub, in its `state/notes.md`. If the user tells the super, the super passes it on.
- A note about several projects, or a general one, stays in the super's `state/notes.md`.

```markdown
### N-003 · 2026-11-09 11:05 · <short title>
- From: user | <orchestrator>
- Idea: <in the user's words where possible>
- About: <part of the project, documents, related tasks>
```

- When a task touches the part of the project a note is about, remind the user: "You had this idea for X; do we apply it now?"
- A note becomes **adopted** when it turns into a task (link the task) or **dropped** when the user lets it go. Then move it to `reports/notes-log.md` with its outcome and date.

## Layout

```
<super folder>\reports\        append-only
├── index.md           one line per task event: created, status change, closed
├── decisions.md       one line per decision, linking to its task
├── issues-log.md      issues resolved or discarded
├── notes-log.md       notes adopted or dropped
├── pile-log.md        items of the pile closed by the super (pile.md)
├── sessions-log.md    every session ever opened and closed, with where its transcript is
├── debug.log          every Orca command and its answer, when debug mode is on (`orca-commands.md`; off by default)
├── skill-feedback.md  incidents and improvements of the skill itself (alpha, below)
└── tasks\<id>\
    ├── task.md        literal request, split by project, contract, status and history
    ├── decisions.md   full decisions of the task
    └── closing.md     final result, summary from each sub, pending items

<super folder>\state\          updated in place
├── tasks.md           tasks not finished yet
├── issues.md          known issues between projects: open and accepted
├── notes.md           notes about several projects, or general
├── focus.md           task in focus and open questions to the subs (pile.md)
├── sessions.md        sessions that are open now
└── lock.md            the session active in this folder (SKILL.md)

<sub folder>\reports\          append-only
├── index.md
├── decisions.md
├── issues-log.md
├── notes-log.md
├── sessions-log.md
├── debug.log
├── outbox.md          items for the super: the sub's part of the pile (pile.md)
└── tasks\<id>\                 same ID as in the super
    ├── task.md          specification received, atomic plan, sessions launched
    ├── decisions.md
    ├── verification.md  one section per atomic task and round
    └── closing.md       what is reported to the super

<sub folder>\state\            updated in place
├── tasks.md
├── issues.md            known issues of its project: open and accepted
├── notes.md             ideas for later about its project
├── sessions.md
├── branches.md          prime branches of autonomous mode (autonomous-mode.md)
└── lock.md
```

## Records

The records are written only by `scripts/record.sh` and `scripts/orca.sh`, one call per event, never by hand. Each call writes the right file in the right format, with the clock's time, and commits only the files it wrote. Writing them by hand cost several calls on a large context and drifted from the formats.

| Event | One call |
|---|---|
| An Orca command | `bash "<skill folder>/scripts/orca.sh" "<your folder>" "<orca arguments...>"`: it runs it, writes the debug line, and gives back one line of key fields (a successful action) or the whole answer (a read: `check`, `worker-read`, `worker-show`, `list`...; a failed command; or with `--whole` before the Orca arguments). A leading `--full` still works as an old alias of `--whole`. Every action prints the path of the file that holds its whole answer, a failed one after the whole answer. `orchestration`, `automations` and `agent` commands (not `agent hooks`) get `--environment local` automatically unless you give a target. |
| A task created, its status changed, closed or cancelled | `record.sh task "<your folder>" "<task ID>" "<status>" ["<title>" "<projects>"]`: the line in `reports/index.md` and the row in `state/tasks.md` (added with the title and projects, removed when the status starts with `closed` or `cancelled`). |
| A session opened | `record.sh session open "<your folder>" "<task ID>" "<handle>" "<orca task>" "<project>" "<worktree>" "<role>" "<agent · tier · model · effort>" ["<transcript>"]` |
| A session's status | `record.sh session set "<your folder>" "<handle>" "<active / idle / blocked ...>"` |
| A session closed | `record.sh session close "<your folder>" "<handle>" "<reason>"`: the row is removed and the line goes to `reports/sessions-log.md`. |
| A decision | `record.sh decision ...` (below). |
| Any other change in your folder | `record.sh commit "<your folder>" "<task ID>: <what changed>"` |

**Queue them during a task.** `--queue` as the first argument (`record.sh --queue task …`, `--queue session …`, `--queue decision …` with the body on stdin, `--queue debug …`) appends the record to `state/pending-records` and writes nothing else: one cheap call, no commit, and the queue survives a crash. A queued decision prints its D-NNN at once. At the task's end, `record.sh flush "<your folder>"` writes every queued record where it belongs, with the time it was queued, in one commit; a record that cannot be written (a session that is not open, say) stays queued, is named, and the flush exits 1. `record.sh pending "<your folder>"` counts them. The `PreCompact` hook flushes before every compact, and the reload block's Health names a queue left behind (`context.md`, "Resetting yourself"). Write directly, without `--queue`, what another session must see now: a session row the super reads, a decision the user is waiting on.

`--no-commit` as the first argument of `record.sh` skips the commit, for a burst of records that ends with `record.sh commit`. The same `PreToolUse` hook (`scripts/guard.sh`) refuses a hand edit of these records (`Edit`, `Write`, or a shell command that writes into one) and names the call to use instead. Creating a missing file and reading the records are never refused.

## Times and encoding

- **Every time comes from the clock** at the moment of writing, never typed or estimated: `bash "<skill folder>/scripts/record.sh" now` prints it (`YYYY-MM-DD HH:MM`). Times written by hand drift.
- **Decisions are written with `record.sh`:** `record.sh decision "<your folder>" "<task ID>" "<title>" "<decided by>" "<yes|no>"`, with the other fields on stdin (Context, Proposed, User chose, Decision, Reason...). It takes the next D-NNN, stamps the time, writes the entry and the line in `decisions.md` (with `· correction`), prints the ID and commits. The signal of a correction is still yours.
- **Files are UTF-8.** Append from bash or with the agent's file tools, never with Windows PowerShell 5.1 `Add-Content` or `Set-Content`, which write the ANSI code page.
- `<skill folder>` is the folder of this skill's `SKILL.md`, wherever it is installed (for Claude Code, usually `~/.claude/skills/orchestrator`); `scripts/render.sh` fills it, with the absolute path of bash, into the settings templates.

## Decision entry

In `tasks\<id>\decisions.md`:

```markdown
### D-007 · 2026-10-26 14:32 · <short title>
- Decided by: user | super in autonomous mode | sub in autonomous mode | sub (within its margin)
- Context: what was happening and who raised it
- Proposed: what you proposed or assumed before the decision (`nothing` if the user decided without a proposal)
- User chose: what the user decided (`—` if the user did not take part)
- Correction: yes | no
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
- D-008 · 2026-10-26 15:10 · <task ID> · <short title> · user · correction
```

**Corrections.** `Correction: yes` when the user chose something other than what you proposed, or set right something you assumed: a different option, a change to your proposal, "no, not like that". Choosing one of your options, or approving your proposal, is not a correction. For every correction, at the same moment:
1. end its line in the top-level `decisions.md` with `· correction`,
2. write a `corrected` signal in `memory/signals.md` that cites the decision (`D-008`); `lessons.md` is rebuilt at the task close (`memory.md`).

The reload's Health section lists every correction whose ID no signal cites yet (`scripts/reload.sh`), so a missed one shows up at the next session start.

Numbering: each orchestrator keeps its own D-NNN, I-NNN and N-NNN series, so the same number exists at several levels. In any message between sessions, and whenever you cite a record that is not your own, put the orchestrator's name first: `super/D-003`, `<sub name>/I-014`.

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

`state/sessions.md` lists the sessions that are open now:

```markdown
| Handle | Orca task | Project | Worktree | Role | Agent | Status | Since |
```

- Handle: the `orca_session_id:` of an independent sub (with its terminal handle and pane key), or the dispatch ID (or the terminal handle) of a worker or an older sub. Orca task: the `task_…` of its start (an independent sub has none; keep its `operationId` instead), which a retry needs (`SKILL.md`).
- Role: sub, spec, test, code, verify or integration.
- Agent: the agent, its tier, and the model and effort used (for example `<provider> · strong · <resolved model ID> · high`).
- For a sub, `launch.sh` records the provider conversation ID in the Agent cell as `conversation=<id>` when available. `revive.sh` uses that ID and the recorded Worktree, agent and model.
- Status: active, idle or blocked.

It lives in `state/`, not in `reports/`, because it is updated in place instead of appended: when a session closes, its row is removed. Their history goes to `sessions-log.md`, never to `decisions.md`.

**`reports/sessions-log.md`** keeps every session for good, so you can always find the transcript of a session that is already closed. One line when a session opens and one when it closes, never edited:

```markdown
- 2026-11-16 10:20 · opened · <session ID, handle or dispatch ID> · <task ID> · <role> · <agent · tier · model> · <worktree or folder> · transcript: <where to find it>
- 2026-11-16 11:05 · closed · <session ID, handle or dispatch ID> · <reason>
```

Where to find a transcript: for Claude Code, `~/.claude/projects/<the folder's path, with every byte that is not a letter or a digit turned into "-">/<session>.jsonl` (for example, `C:\Git\x` gives `C--Git-x`). It is kept even with the automatic memory off (verified), but Claude Code deletes old transcripts after `cleanupPeriodDays` (30 days by default); for any worker, `orca.sh "{your folder}" orchestration worker-read --dispatch "<id>" --source transcript`; for any agent, `orca.sh "{your folder}" search`.

## Autonomous mode

When the user ends autonomous mode, the super gives them the list of decisions made in that mode, so they can review them, and every pair original → prime branch to decide on (`autonomous-mode.md`).

## Skill feedback

During the alpha, the super keeps `reports/skill-feedback.md`: what in the skill itself was wrong, missing or failed in practice, and what could be better. It is not a known issue of a project: it is input for the next version of the skill, which only the user changes.

- **Incidents** (`SI-NNN`): the skill was wrong, missing or failed. **Improvements** (`SM-NNN`): it worked, but could be better. **Works well** (`SW-NNN`): what to keep, so the next version does not break it: what, why it works, evidence.
- Each entry: date, task ID, what happened, evidence (message, dispatch, issue), proposed change, status (`open` or `done`).
- Write the entry at the moment, like a decision. A sub reports its own to the super, which records them.
- Entries are appended; only the status changes, to `done`, when a version of the skill includes the change.

## Alpha report

When the user asks to "prepare an alpha report" about something that happened, gather, without any secret:
- the lines of `debug.log` around it (commands and answers),
- the sessions involved, from `sessions-log.md`, with where their transcripts are,
- the decisions, issues and task status involved,
- the same from each sub involved: the super reads the subs' reports, never edits them.

Write it in the files language, in the format of the repository's issue template (`.github/ISSUE_TEMPLATE/alpha-report.md` of the skill's repository), and give it to the user. Opening the issue is the user's decision.
