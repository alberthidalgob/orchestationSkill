# Memory

An orchestrator's context is lost when its session restarts or is compacted. Everything it must not forget lives in files, and it reloads them at the right moments. This file defines what each orchestrator remembers, how it tags what it knows, and when it reads and writes it.

Each orchestrator keeps its memory in the `memory\` folder of its own folder. It is local state, like `reports\`, and it is not shared between orchestrators: a sub's memory applies only to its project.

```
<super folder>\memory\
├── contracts.md     how the projects connect (super only)
├── signals.md       append-only log of what worked, what failed, what the user corrected
├── tools.md         maintenance tools the user approved: path, how to run, the user's rules
└── lessons.md       what the orchestrator has learned, rebuilt from signals.md

<sub folder>\memory\
├── signals.md
├── tools.md         maintenance tools the user approved: path, how to run, the user's rules
└── lessons.md
```

The sub's `PROJECT-MAP.md` is also memory: see "Fingerprints" below and `project-onboarding.md`.

## Only these files

Some agents have an automatic memory of their own, kept outside the workspace (`agent-support.md`). It is turned off in every orchestrator folder for every agent that has one. For Claude Code, with `.claude\settings.json` (`"autoMemoryEnabled": false`, from `templates/claude-settings.json`), for two reasons:
- **One source of truth.** Two memories would drift apart, and the automatic one follows none of the rules below: no confidence tags, no scope, no signals.
- **No leaks between orchestrators.** Inside a git repository, Claude Code shares one automatic memory between the repository root and all its subfolders (verified): the super's memory would reach every sub.

The setting is not inherited by subfolders (verified), so each orchestrator folder has its own copy. If your context still shows an automatic memory, the setting is missing in your folder: do not use that memory, and tell the user (the sub through the super).

## Confidence of what you know

Every fact you store in memory or in `PROJECT-MAP.md` carries one tag:

| Tag | Meaning | What to do with it |
|-----|---------|--------------------|
| `EXTRACTED` | Stated in a source: the project's code or docs, a sub's report, or a decision with the user. Cite the source. | Rely on it. |
| `INFERRED` | Deduced by you, not stated anywhere. | Use it, but say it is an inference when you pass it on. Confirm it at the first chance. |
| `AMBIGUOUS` | Sources disagree, or the fact is unclear. | Do not act on it. Ask: the sub asks the super, the super asks the user. |

A fact moves from `INFERRED` or `AMBIGUOUS` to `EXTRACTED` only when a source confirms it. Record what confirmed it.

## Contracts map (super)

`contracts.md` is the super's memory of how the projects connect. Only the super writes it. Its content comes from the decisions taken with the user and from the subs' reports; the super does not read code to build it beyond the reading it is already allowed.

```markdown
| ID | Rev | Consumer | Provider | Interface | Format | Confidence | Source |
|----|-----|----------|----------|-----------|--------|------------|--------|
| C-001 | r2 | A | B | POST /documents | multipart PDF → JSON <schema doc> | EXTRACTED | D-004, D-019, B's docs/api.md |
```

- One row per interface between two projects. Name projects, never sub handles.
- A sub that keeps its own copy of the contracts it touches adds a `Paths` column (repo-relative paths or globs, in backticks), or lists them as bullets under `## Contract paths` in its `memory.md`: `review.sh short-path` refuses the short path for a diff on those paths (`sdd-cycle.md`, "Short path").
- Update it at the moment the contract is agreed or changed, together with its decision entry. It is updated in place; the history stays in `decisions.md`.
- **Who is affected:** before a contract change goes to the user, find every row with that interface or that provider. Each consumer's sub must be consulted first. Include that list in what you take to the user.
- **Revisions:** every change to a contract raises its revision (`r1`, `r2`...). Task specifications cite the contract with its revision (`C-001 r2`), so a sub always knows which version it is working to.
- **After a change**, send the new revision to every sub affected (consumers and provider) at once, and wait for each to confirm it has updated its work. A sub that receives a revision older than the one it has, or works to an older one than the map, raises it to the super.

## Signals and lessons

**`signals.md`** is an append-only log. Write a signal at the moment it happens:

```markdown
- S-012 · 2026-11-08 10:40 · <task ID> · corrected · <topic> · <what I did or assumed> → <what was right>
```

Signal types:
- `corrected`: the user corrected you (an interpretation, a decision, a format, a preference). The most important type. When the correction is a decision, cite it (`D-008`): the reload checks that every decision marked as a correction has its signal (`reports.md`, "Corrections").
- `dead_end`: an approach, source or command that did not work. Say why, so it is not tried again.
- `useful`: a source or approach that answered a question well.

**`tools.md`**

One entry per tool the user approved for this orchestration: its name, where it is, the command to run it, and the user's rules for it (what it may and may not be used for). Write it when the user approves the tool. Never write a key, token or password in it: say where the tool keeps its own credentials. A tool listed here is a convenience for the orchestrator; it is not part of the skill, and a worker uses it only if its specification says so.

Before you write one (ideas from task-observer):
- **Is it already there?** Search `signals.md` for the same rule (`grep -i <key word> memory/signals.md`). If it is, write the new signal with `same as S-007` in it, so the lesson gets one more citation instead of a second wording.
- **Will it happen again?** A one-off that no later task will meet (a typo in one file, a server down for an hour) is that task's context, not a signal: it goes in the task's report.
- **Is it the second time?** When a lesson you already have is broken again, a better wording will not stop a third. Propose a barrier to the user instead (a hook, a check in a script, a default in the config, a line in the specification template) and record the proposal with the signal (`second violation of S-007, proposed: ...`).

**Checkpoint at each task boundary.** When a worker reports `worker_done`, and when you close a task, write the signals still pending from it before anything else. If the user corrected nothing and nothing failed, write the one line `Signals: none` in the task's closing report instead, so the checkpoint is on record without filling `signals.md`. At task close, run `record.sh flush`, preview and apply the safe list from `cleanup.sh`, then `/compact` (`context.md`, "Resetting yourself").

**`lessons.md`** is rebuilt from `signals.md` once, when you close the task (with the flush in the checkpoint above), not at each signal: a signal only appends a line to `signals.md`. It is the file you read at session start, so keep it short. Sections, in this order:

1. **Corrections from the user.** Every `corrected` signal is a confirmed lesson at once: the user is the authority. If the user later corrects it again, the newest one wins.
2. **Confirmed.** A lesson backed by `useful` signals from at least two different tasks.
3. **Tentative.** A lesson seen once. Use it, but do not treat it as established.
4. **Contested.** A lesson with both positive and negative signals. The most recent signal decides, and say so when you use it.
5. **Dead ends.** What not to try again, with the reason.

Each lesson cites its signals (`S-003, S-012`). Drop a tentative lesson when 90 days pass without a new signal for it. Corrections and dead ends stay until a newer signal overrides them.

**Scope:**
- A sub's lessons are about its project only. Never copy lessons from one sub to another, and the super does not carry them between subs.
- The super's lessons are about coordination and about the user: how they like decisions presented, what they approve without discussion, what they always want to see.
- Lessons never reach worker sessions as they are. If one matters for a task, the sub turns it into a constraint in the task specification, within what that session may see. A test or code detail in a lesson must never leak across the blind-test boundary.

## Fingerprints (sub)

`PROJECT-MAP.md` ends with a **Fingerprints** section: the SHA-256 of each file the map was built from (rule files, test configuration, the documents classified as behavior or tests), and one line with the project's tree, `Tree: <default branch> <git rev-parse <branch>^{tree}>`. The file hashes say which known file changed; the tree says that a file was added or removed, such as a new rule file or test folder, which no hash can see. An empty project has only the tree line.

```markdown
## Fingerprints
| File | SHA-256 | Checked |
|------|---------|---------|
| AGENTS.md | 3f2a9c4e71b8 | 2026-11-08 |
```

At the start of each change, always recompute them with `sha256sum < file` (never `Get-FileHash`). Write at least the first 12 hex characters; the reload lower-cases the stored hash and compares it as a prefix of the full one. A shorter or non-hex value is reported as "changed (bad hash)".

- **Same hash:** the map is still valid for that file. Do not reread it.
- **Different hash or missing file:** reread that file only, update the map and the fingerprint, and follow the upkeep rules in `project-onboarding.md` (send to the super; the user approves again if the classification changes).

## When to read

**Automatically, in Claude Code.** Each orchestrator folder's `.claude/settings.json` (from `templates/claude-settings.json`) has a `SessionStart` hook that runs `scripts/reload.sh` at startup, on resume, on clear and **after every compaction**. The script prints into the session's context, with a size limit per file:

- **Both:** who you are (level, name, folder), `.orchestrator.json`, `state/lock.md`, the focus (super: `state/focus.md`; sub: `pile.sh focus`), `state/tasks.md`, `state/sessions.md`, the titles of `state/issues.md` and `state/notes.md`, the last 30 lines of `memory/lessons.md` (with a pointer to the rest), and a **Health** section. Of `.orchestrator.json` it prints the level, the name and only the keys that differ from the defaults; the header lists the sections printed.
- **Super:** also the pile's counts (`pile.sh count`) and `memory/contracts.md`.
- **Sub:** also `state/branches.md`, `CONTEXT.md`, and which files of `PROJECT-MAP.md` changed since the map was built (it recomputes the fingerprints): reread only those.
- **Sub, also:** a short routing rule after the focus (out of focus, a question or report goes to the pile, then one `worker_done` or, for an independent sub, the same content as mail to the super; `roles/sub.md`). It is printed in the summary too.
- **The super bot** gets a summary instead: `reload.sh --summary` prints the focus, Health, the usage limit and a `Full memory:` line with the command that prints the rest. Run that command when you need the lists, lessons or lock. Orchestrator folders keep the full reload.

**Automatically, in Antigravity.** Each folder an Antigravity session can run in has `.agents/hooks.json` (from `templates/agy-hooks.json`), whose `PreInvocation` hook runs the same `scripts/reload.sh` before every model call. At the first call of each user turn (`invocationNum` 0) it injects the same block as an ephemeral message; on the other calls it injects nothing. An ephemeral message is not kept in the conversation, so it comes back at every turn, which also covers Antigravity's compactions (verified, `agent-support.md`).

It prints the content, not an instruction to read it: a model treats hook output as context, not as orders (verified, `agent-support.md`). Read the block before acting, as your memory. It is a copy; the files stay the source.

**Health** warns about memory that is not being kept:
- decisions marked as corrections that no signal cites yet, and decisions with no `Correction` field (`reports.md`, "Corrections"),
- `signals.md` newer than `lessons.md` (the lessons will be rebuilt at the task close: informative while a task is open),
- uncommitted changes in the folder.

Health is informative. Act on it before anything else only for records that were never flushed (queued records not written, uncommitted changes in the folder). Missing signals you write at the next checkpoint, and stale lessons you rebuild at the task close.

**By hand,** when there is no reload block in your context (an agent without the hook, or the hook failed), or when you notice you lost context: run `bash "<skill folder>/scripts/reload.sh" "<your folder>"` and read its output (with the folder as argument it never waits for stdin), or read these files yourself:

- **Super:** `state/lock.md` (first: `SKILL.md`), `state/focus.md`, the pile's counts (`scripts/pile.sh count`), `state/tasks.md`, `state/sessions.md`, `state/issues.md`, `state/notes.md`, `memory/lessons.md`, `memory/contracts.md`.
- **Sub:** `state/lock.md`, `pile.sh focus "<your folder>"` (the super's `state/focus.md`), `CONTEXT.md`, the project's rule files (`project-onboarding.md`), `PROJECT-MAP.md`, `state/tasks.md`, `state/sessions.md`, `state/branches.md`, `state/issues.md`, `state/notes.md`, `memory/lessons.md`.

The reload does not include the project's rule files: the sub reads them itself at session start (`project-onboarding.md`).

Read only what you need beyond that: the open tasks, and then only the task in focus. Do not read every past task. Go to `reports/index.md` or a past task's folder only when a lesson or the user points to it.
## When to write

If `memory/` is missing, create it (`mkdir -p memory`) before the first write.

- A signal: at the moment of the correction, the failure or the useful finding. `lessons.md` is rebuilt at the task close, not now.
- A contract row: at the moment the contract is agreed or changed, with its decision.
- A fingerprint: whenever you build or update the map.

## Pending

- The same reload for Codex, through its own hook (`agent-support.md`); Antigravity has its compact reload already.
- Signals proposed from the other records that are always written (issues, the pile, skill feedback). Corrections already are: every decision says whether it was one, and the reload lists those with no signal.
