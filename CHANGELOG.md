# Changelog

## 0.3.0-alpha.10 · 2026-12-16

### Added
- `templates/gallery/`: five icons from pixel-icons (spain-flag, eu-flag, la-rioja-flag, snail, red-sombrero). The gallery copy drops `spain` from la-rioja-flag and `europe` from spain-flag, so "Spain" and "Europe" each pick one flag.
- `revive.sh`: resumes a dead sub in a new terminal with its own Claude, Codex or Antigravity conversation. `launch.sh` records the conversation id in `state/sessions.md` (from Orca's database, else the provider's transcripts) and a pending id is looked up again at revive. The revive counts as done only if the agent stays running; the new Orca session id is filled in when the super next mails that sub.

### Changed
- Status plugin, from a security review:
  - It is installed as a folder copy (`orca plugin install`), no longer with `orca plugin dev load`, so later edits in the checkout do not run without approval. Only the user reviews and runs `orca plugin update`: an update that asks for no new access keeps the approval.
  - With several supers it asks for `workspacePath`; it does not follow links under `subs/`, checks the config's types, limits the size and type of what it reads, strips all terminal control and bidi characters, and never runs a bare `bash.exe` or `orca.exe` from the current folder. The README says the skill's scripts are trusted code.
  - It finds Git Bash from Orca's worker environment and shows and logs why the status is unavailable; the tooltip keeps the skill folder visible.
- `statusline.sh`: out of focus and sub setup are grey, the super label blue; red stays for the hard context limit.
- A replaced dead session's lock is released (`session.sh replace-lock`), and lock questions go to the super's pile.
- Pile items close by themselves: when the super answers an item, and when the super records a task as closed (all subs' items of that task). A sub's own task close keeps its items until the super acts.
- Task close cleans up sessions, workers and worktrees in one pass where Orca confirms the release; `reload.sh` Health shows stale locks and worktrees.

## 0.3.0-alpha.9 · 2026-12-13

### Added
- Wave 11, the orchestrator's state in Orca:
  - `orca-plugin/orchestrator-status`: an optional Orca plugin. A status bar item shows the super's focus, pile counts and subs; its sidebar panel shows the tree with focus, open tasks, context and limits. The user loads and approves it (`orca plugin dev load`, see its README).
  - `worktree-meta.sh <super workspace>`: copies each registered sub's status line to its Orca worktree comment. Optional; errors never fail the caller.
- `templates/gallery/`: 203 pixel icons, the role icons (super, sub, worker) and `pick-icon.mjs`, which suggests an icon from `catalog.json` by keyword with no model call. The 8 earlier icons stay, under the theme "classic".

### Changed
- `super-bot.md` rule 8: Orca's chat view shows no status line. With the plugin loaded its status bar shows the state; without it a Claude bot ends each reply with the short line, as a Codex bot does.
- Wave 12, from the super bot's improvement log:
  - Super bot: Orca may allow only a greeting on the first turn; the role comes on the next one. The owner owns `SOUL.md` (new "Owner's scope and instructions" section in the template); setup reads it back whole and checks the bot's hooks and `statusLine`. A chat question left unanswered when another wake arrives moves to one `needs-you` item. `bot new-chat` runs only after the reply is sent.
  - The focus follows the conversation: on each owner message the super compares the project with `state/focus.md` and sets it first. Mail from another project goes to the pile and is relayed with its source.
  - `roles/super.md`: "Spec closed, launch?" before a sub's first launch; read-only research workers before a sub exists; parking and resuming a task (`pile.md`); project status from the sub's report, never from the full test suite.
  - `orca.sh`: `--body-file` and `--spec-file` paths like `/c/...` are passed to Orca as Windows paths on Git Bash. `orca-failures.md`: never filter the output of commands that create something, plus the Needs you nudge, `ENOENT` paths and the reply hint.
  - `spec.sh --to <receiver>`, and every spec states the write scope: own worktree or folder only, also through links and junctions. `record.sh` checks a decision's body before taking the lock. `guard.sh` ignores `cd` inside heredocs, PowerShell here-strings and `$'...'` quotes.
  - `launch.sh --independent` refuses a second sub in a folder where Orca still lists a live agent or terminal; `--replace-dead` overrides it, and the automatic resume uses it after confirming the old session is gone.
  - `create-sub.sh --icon auto` picks the sub's icon with `pick-icon.mjs`; without Node.js it keeps Orca's default and reports the icon as pending.
  - `quota.sh` and `usage-limits.md`: only a Claude Code terminal with the skill's status line refreshes the Claude limits file; Orca's chat view does not.
  - Setup: `codex debug models` lists Codex models; stale Orca repo entries are shown and removed with the owner's OK; the repo id is `result.repo.id`, not the envelope's `id`; a new project gets `CONTRIBUTING.md` as its first task by default.

## 0.3.0-alpha.8 · 2026-12-04

### Changed
- Wave 10, from a super bot's live feedback:
  - `statusline.sh`: run by hand with a folder, it no longer waits for ever on an open stdin. With a folder it reads the hook's JSON with a 2-second timeout, so bot settings keep working unchanged.
  - `guard.sh`: in debug mode a raw `orca` call (except `--help`) is refused and the `orca.sh` form is printed, so `debug.log` has every Orca call.
  - `orca.sh`: after an accepted send to `orca_session_id:<id>`, it warns when Orca no longer lists that session: the message waits in its inbox until the sub is relaunched. The send's exit code is kept.
  - `super-bot.md`, new "The owner's words and the facts": read a sub's latest decisions before relaying an owner decision on its report; search `reports/` and `memory/` before research; quote the owner verbatim and read non-trivial decisions back once; mark unchecked business facts "unverified"; non-text inputs (a tool install needs the owner's OK and goes in `memory/tools.md`; subs ask through the super).
  - `context.md`: ask connectors and tools for large output in smaller pages.

## 0.3.0-alpha.7 · 2026-12-01

### Changed
- Wave 9, from a live test run:
  - `orca.sh`: in debug mode a message body is logged as `<body: N chars, first line: "...">`, one line per command. `orchestration check` prints Orca's text format instead of JSON (`--json` still wins). A send to `orca_session_id:<id>` that Orca refuses with `session_caller_terminal_agent` is retried once to that session's terminal.
  - `launch.sh --terminal` (a fix round to a kept worker) sends no `--agent`, `--model`, `--effort`, `--worktree` or creation flag; Orca refused them with `agent_unconfigured`. New `orca-failures.md` entry.
  - `record.sh`: the flush commits the emptied queue, so the folder is clean afterwards.
  - New `quota.sh --all [<folder>]`: one line per provider, `ok N%`, `low N% resets <time>` or `unknown (<reason>)`, read before a worker's agent and model are chosen. `unknown` means not measured, not free (`usage-limits.md`).
  - New `review.sh done-claim <worktree> <base> <sha>...`: checks a worker's reported commits against git and counts uncommitted files; run before every review.
  - `agents-and-tiers.md`: one fallback order (the `fallback` key, default `["claude", "codex"]`); Antigravity model ids must be names `agy models` lists; small open models through opencode never run a writing worker. A spec or design review uses `strong` only when its quota allows, else `standard` recorded as a decision.
  - `pile.sh close` names the argument order when the item ID comes first; `set-focus` with free text names the four forms. `orca-commands.md`: `check --all` and `--peek` to find a report already marked handled.
  - Setup: `state/`, `reports/` and `memory/` get a `.keep`; `.gitignore` ignores `*.stackdump`; Python is never assumed; `.orchestrator.json` is edited in place, one key at a time.
  - Known limit: pile item IDs are matched as kebab-case, so a sub folder made by hand with a space in its name cannot close its items. `create-sub.sh` only makes kebab-case names.
- Review v3 (wave 8):
  - `continuation.sh`: a failure before Orca is counted in `prestart_failures`; a permanent one, or the third transient one, exits 1 with no new wake (the queued line goes to `.dead` after three), instead of a 5-minute loop. `hit` without `-- <argv>` takes the start arguments from `state/launches/<dispatch>.argv`. An unknown reset time defers the wake by an hour. `wake` holds the folder lock only to pick the checkpoint. The header says who writes the checkpoint.
  - `resume.sh`: `--drop` without `--provider` cleans every provider's queue. A queued start is skipped only for a live, active dispatch of the same task in the same terminal or worktree, else it goes to `.reconcile`. A lock timeout prints `resume: lock timeout on <queue>, nothing replayed` and exits 1. The automation's prompt says to run a long replay in the background or with a 10-minute timeout. Exact skill path, mixed path forms.
  - `launch.sh`: small fixes; the Claude limits file honours `CLAUDE_CONFIG_DIR`.
  - `pile.sh set-focus <super folder> task|project|setup|clear` writes `state/focus.md` atomically in the one format `focus` reads, keeping the other lines (`clear` keeps the open questions). `focus` matches in any case and prints `unparsed` for a file it cannot read. New `pile.sh root <folder>`.
  - `reload.sh`: the header lists the sections printed; lessons print the last 30 lines with a pointer; the configuration prints level, name and only the keys that differ from the example.
  - `tokens.sh`, `quota.sh`, `statusline.sh` build Claude's paths from `${CLAUDE_CONFIG_DIR:-$HOME/.claude}`. The status line keys its cache on the folder `pile.sh root` resolves.
  - `orca.sh` logs through `record.sh --queue debug`. `review.sh` resolves a relative folder first, and the new `review.sh short-path <folder> [<base>]` decides the short path (at most 5 code files, no contract path, `short_path` key, default true, copied to a new sub). `render.sh` and `create-sub.sh` fill the hooks' Git Bash path with `cygpath`. `guard.sh` catches `cd` on a later line, in `{ }`, `if`, `builtin`, `cd --`, `pushd`, `Push-Location` and `Set-Location`. Known limit: chained directory changes are resolved from the tool's starting directory.
  - Docs: pointers fixed, scripts instead of raw `orca` in examples, placeholders quoted, no real project names in the rules, the focus format, the short path by default, `CONTRIBUTING.md` cycle rows, and `super-bot.md` split into the always-read rules and `super-bot-setup.md`.
- Review v2 (wave 7):
  - `reload.sh` (the startup hook) makes no Orca call. With launch records it prints the `continuation.sh scan` command instead of running it, and its lists are capped at 50, 20 and 10 lines. `pile.sh focus <folder>` prints a sub's focus from the super's `state/focus.md`; the sub's status line and reload use it, and the super sends no focus mail.
  - `continuation.sh`: a second hit of the same dispatch reuses its checkpoint, even under another task name (`scan` and `hit` no longer make two), and older duplicates are superseded with their wakes dropped. A start blocked before Orca leaves the checkpoint paused with its wake, instead of `resuming`. An independent session missing from one list is checked by its terminal or pane, and is relaunched only after a confirmed exit or two complete inventories without it. `scan` names the task from `--task` or `--task-title`.
  - `resume.sh --run` keeps its automation as a near retry 5 minutes on until the queue is replayed, and prints a note to run in the background when more than one command is queued. A second run that finds a live run lock prints `resume: a run is in progress` and rearms. `resume.sh --drop --task <id> | --task-title <title>` drops a task's queued starts; `launch.sh` calls it after Orca accepts a start by hand, and the replay skips a task with a live dispatch.
  - `SKILL.md`: the own-folder rule names autonomous mode's operations. The short path is the default; a project opts out in the super's `reports/decisions.md`.
  - Docs split: `references/usage-limits.md` (usage limits, checkpoints, automatic resume) out of `context.md`; `sdd-cycle.md` into `blind-tests.md`, `change-folder.md`, `contracts-and-parallelism.md`, `verification.md` and `review-switch.md`. Script internals moved from the references into the script headers.
  - `statusline.sh`: a sub's line reads its focus with `pile.sh focus`, and a change in the super's `state/focus.md` invalidates its cache. The reload's manual wake hint quotes its paths.
- `references/super-bot.md`, `communication.md`: a super bot may start an orchestrated task in its own chat (`--to "bot:<name>" --chat new --type handoff`), when to and when not to, and the items rule (`--item <n>`). A single bot with modes was considered and left for after the alpha. Two points to verify live are marked there.
- `references/super-bot.md`, `orca-commands.md`: Orca's own features for the super bot: `orca automations watch-pr` instead of polling a pull request, and `orca bot connectors` (super bot only). Rule 9 and `SOUL.md` now say the standing permission for `orca bot new-chat` is the owner asking.
- `templates/super-bot-SOUL.md`: two lines pointing to per-task chats, `watch-pr` and the connectors.
- `scripts/tokens.sh` counts each call once: one per `requestId` (else `message.id`) with the last line winning, across all the files of a label. It skips `toolUseResult` lines and files older than the window. The folder name encoding turns every byte that is not a letter or a digit into `-`. The workspace counts itself and `<workspace>-subs-*` only, never a sibling such as `<workspace>-old`; an `--also` folder counts itself and every folder under it. Earlier counts and budget figures were 1.5 to 3 times too high (live check: 25.7M before, 13.8M after, same window).
- One `PreToolUse` hook, `scripts/guard.sh [<workspace>]`, replaces `guard-cd.sh` and `guard-records.sh` in every template. The two old names stay as wrappers for installed settings; `codex-hook.sh guard` has `guard-cd` and `guard-records` as aliases. A call with no trigger word in `tool_input` exits 0 without a subprocess.
- The super bot's `SessionStart` hook runs `reload.sh --summary`: the focus, Health, the usage limit and a `Full memory:` line. Orchestrator folders keep the full reload. Fingerprints are lower-cased and need at least 12 hex characters, else the file is "changed (bad hash)".
- `scripts/statusline.sh` caches its line in `state/.statusline.cache` (keyed by the input and the files' times) and forwards to Orca only when the input changed. New workspaces and subs ignore `state/.statusline.cache*`; Health ignores it. In an existing workspace, add it to `.gitignore` by hand (`references/workspace-setup.md`, "Later changes").
- `"debug"` is `false` in `orchestrator.example.json`; `create-sub.sh` gives a sub the super's value.
- A sub's reload (full and `--summary`) prints the out-of-focus routing rule after the focus (`roles/sub.md`).
- A task stopped mid-work by its agent's usage limit is continued on its own: `scripts/continuation.sh hit` saves the task, its session, a checkpoint and the original `worker-start` arguments (`-- <argv>`) (or, for an independent sub, `--session <id>` and the independent launch arguments) in the orchestrator's `state/continuation/`, and queues one wake through `resume.sh` at the real reset plus 5 minutes, or records why the reset is unknown. The wake sends `Continue where you left off. Next: <next>.` to the same session when it is alive, or starts one from the checkpoint; it cleans up a completed task and rearms once when the limit is still exhausted. Tested by fixture only (`tests/quota-continuation.sh`, run with `tests/run.sh`); not verified live.
- Every agent's own limit is read by `scripts/quota.sh`, which `launch.sh` now uses. Claude is read from the status-line file (five-hour is short, weekly is long), Codex from its newest rollout (primary short, secondary long). Antigravity and other agents cannot be read.
- `launch.sh` applies the gate per kind: a short window needs `--essential` from 80 % and is refused from 95 %; a long window is refused only from 95 %. When the quota cannot be read, it uses the last reading kept in `state/resume/<provider>.last` (four columns: time, used, kind, reset; valid 5 hours for short, 7 days for long). A refusal with no known reset prints `reset-at: <time> (not queued)` and queues nothing. Repeated refusals wait longer each time (a backoff counter, 30 minutes up to 4 hours).
- The resume state moved to `state/resume/` (one set of files per provider: queue, automation, orphans, dead, reconcile, failures, lock). Old `state/resume-queue*.sh` and `.resume-automation*` files are migrated on the next call.
- The resume automation is listed first, its id is read from `result.automation`, orphans from a failed delete are retried, and its prompt is in English: `Continue where you left off. Usage-limit queue due: run bash "<skill>/scripts/resume.sh" "<workspace>" --run <provider>.` The reload prints a "Usage limit" section with what to run. `resume.sh --drop` unqueues one command.
- `resume.sh --run` replays only `launch.sh` and `continuation.sh wake` lines. Exit 0 removes the line; exit 3 with a time keeps it and reschedules; other failures are counted, and the third moves the line to `.dead`. A launch that may have started, or that a run was interrupted on, moves to `.reconcile` for the owner to check. Failed runs wait 1800, 3600, 7200, then 14400 seconds. It prints `run: N done, N kept, N dead, N reconcile` and `attention: <file>` for each file that needs a look.
- `launch.sh` records the arguments of every worker start in `state/launches/<dispatch>.argv` (an independent start has none). `continuation.sh scan` reads the last 40 terminal lines of those sessions for the agent's limit message and reports "ended without a checkpoint" for any it finds; `reload.sh` runs it in full mode. The limit messages are not verified live.
- **Subs start as independent sessions** (D0-3, D0-4, D0-7; plan 5.4). `launch.sh <folder> --independent --agent A --worktree path:<sub folder> (--spec-file F | --prompt TEXT) [--model M] [--effort E]` runs `orca agent launch ... --surface terminal --json` through `orca.sh`, with the same quota gate, launch lock and unknown-model retry; any `worker-start`-only flag is refused with exit 2. It prints `session: term=<handle> pane=<paneKey> op=<operationId>` and then `session-id: <id>` or `session-id: pending (orca agent list --worktree <sel>)`. A lost reply prints the `operationId` and the `--retry-launch` command, never a fresh launch; a quota refusal queues the line with `--independent` kept. Workers stay on `worker-start`. An old sub that still has a Dispatch keeps working and moves at its next task boundary.
- `scripts/session.sh pane|alive|pane-for-id` reads `orca agent list --json` (exit 0 listed, 1 absent, 2 unavailable). A listed session in state `done` counts as open. The lock of an independent sub has Kind `agent session` and Identity `orca_session_id:<id>`.
- `continuation.sh hit --session <id>` checkpoints an independent sub. Its wake mails the checkpoint (`--type dispatch`) to `orca_session_id:<id>` when `orca agent list` lists it, falls back to the same pane's terminal handle when Orca answers `session_caller_terminal_agent`, and starts a new independent session only when a complete list lacks the ID. An unverifiable list is never "gone". `resume.sh` replays independent starts and keeps the `--retry-launch` command in `<P>.reconcile`. `cleanup.sh` reports `independent session <id>: open` (or `unverified`) and never closes it.
- Docs: a sub's next task is mailed to its `orca_session_id:`; an independent sub mails its report and questions to the super in place of `worker_done` and `ask` (it has no Dispatch). Known: `scripts/reload.sh` still hard-codes `worker_done` in its sub guidance.
- A wake counts as delivered only when Orca answers `ok: true` with no `follow_up`; an unverifiable session is reconciled, never treated as gone. `rearm` prints "rearmed" only when the wake was scheduled; otherwise it prints an error and keeps the exit code.
- `create-sub.sh` ignores `state/launches/` and `state/continuation/` in the sub's `.gitignore`.
- A timed-out launch leaves the current owner's lock in place. Resume replay saves progress per command and retains an unconfirmed dispatch for reconciliation before continuing.
- Project and sub folder onboarding now selects and stages icons before Orca registration, then records the verified icon or the pending settings change.
- Docs: every `orca` call in the skill goes through `scripts/launch.sh` or `scripts/orca.sh`; agents are checked with `orca agent installed`, not `where`; `orca bot item comment` takes `--text`; the session lock's liveness is read from `orca agent list --worktree`. The weekly review's terminal form gives the full flags. The skill explains why the sub creates its workers' worktrees itself.
- `references/context.md`: the `/compact` example waits with `terminal wait --for tui-idle` instead of a fixed `sleep`.
- `lessons.md` is rebuilt once, at the task close, and Health is informative: only records never flushed need action at once. `references/super-bot.md` has a turn policy for a routine wake (read the focus, settle, route by a table, say nothing when nothing needs the owner).
- Doc fixes: `reports.md` loses a stray tree line and a `reports` field that does not exist; the weekly review sits after the numbered flow in `roles/super.md`; `memory.md` points to `memory/signals.md` and no longer lists Antigravity's reload as pending; the README layout, `docs/ALPHA.md` and `CONTRIBUTING.md` match the scripts and hooks; `templates/gallery/flask.svg` added; `"bot"` leaves `orchestrator.example.json` and the bot setup adds it; the handwritten status line leaves the pile example and the bot rule applies only to a Claude bot.
- `cleanup.sh` (c70cf5f): no `--ignored`, so ignored untracked files no longer block a removal; prunable (missing) worktrees are pruned through Git; ordinary cleanup keeps every branch, and `--retain ... --delete-branch` asks Orca to delete one safely.
- `create-sub.sh` (f26f14d): finds the right repo id, reports setup failures, copies `agents` and `review` from the super besides `language`, `debug`, `limits` and `tiers`, validates a supplied icon PNG (a different one is marked pending), and commits only the skeleton paths it wrote.
- `orca.sh` (0b2630a, 7da7fbb): keeps the key fields failures need, truncates long values, prints the whole answer and the saved path on a failure; `--whole` replaces `--full` (kept as an alias); orchestration commands get `--environment local`. Scripts call it with `--whole`.
- `statusline.sh` (2394f52): the forward to Orca runs only on a cache miss, in the background, with its own timeout.
- `json-fields.awk`, `spec.sh`, `squeeze.sh` (e6908fb): BOM-safe JSON fields; `spec.sh` has the kinds `review-tests` and `review-code`; `squeeze.sh` saves to `${TMPDIR:-/tmp}/orchestrator-out` by default; scripts are stored with LF.
- `reload.sh`, `codex-hook.sh` (b64c41f): hook edge cases fixed.
- `launch.sh` (779a6a2): a resume that could not be queued is reported as not queued; one retry with the agent's default model after a pre-start unknown-model rejection, with a warning naming the tier to fix.
- `resume.sh` (275f208, 4c0716e): no `--model` for a tier without one; starts go through `launch.sh`; a modeled tier's automation uses `--extra-agent-args` without `--reuse-session` (Orca refuses the pair), so it runs in a fresh session.
- `view.sh` (3a365fa): new; builds the view of a mixed document from exact heading titles (`project-onboarding.md`).
- `review.sh` (4a9b795): reads only the top-level `review` block (`/review/enabled`, `/review/phases/<n>` with `json-fields.awk`), so a nested `agents.review` is never taken for it; an explicit empty `phases` list is off.
- `cleanup.sh` (4a9b795): ordinary cleanup refuses whenever any agent session is listed in the worktree, even one in state `done`, and says why it kept the worktree.
- `reload.sh` (4a9b795): the completion guidance follows the session kind: an independent sub (`Kind: agent session` in its lock) mails its report to the super; other sessions send `worker_done`. Full and summary reloads.
- Docs (4a9b795): a discard tags every unmerged work-branch tip as `archive/<prime>/<work branch>` before deleting it (`autonomous-mode.md`); a session opened by the resume automation only runs `resume.sh <folder> --run <provider>` and takes no lock (`context.md`, `session-lock.md`).
- `resume.sh` (cbb974e): the automation is named `orchestrator-resume <base> <provider> <checksum of the folder>` and is only touched when its prompt proves the same folder and provider (older names are still recognised); the wake is at least 120 s ahead and rounded up to a whole minute; the prompt now runs only the replay: `This session only runs: bash "<skill>/scripts/resume.sh" "<folder>" --run <provider>. …`.
- `launch.sh` (dc4296f): a spec piped on stdin (`--spec-file -`) is saved to `state/launches/specs/<stamp>-<pid>.md` before the start, so the queued line and the argv record replay the same text; `--independent` accepts `--environment local` only.
- `orca.sh`, `session.sh` (dc4296f, 56cc3ef): `orca.sh` pins `orchestration`, `automations` and `agent` (not `agent hooks`) to `--environment local` unless a target is given; `session.sh` goes through `orca.sh`, so an exported `ORCA_ENVIRONMENT` never reroutes it.
- `record.sh` (9a31415, 6112920): every write is checked, and a failed write keeps its record queued; the lock is `lock.sh` on `state/.record.lock`; a flush commits only the files it touched and never stages unrelated ones (no `mapfile`); each queued row has a stable id, so an interrupted flush replays without duplicates.
- `continuation.sh` (601e9d6): scan never re-hits a replaced dispatch, and `hit` ignores a stale dispatch or session; wake honours the unknown-reset backoff; a `pending` session ID is never stored: the checkpoint keeps term, pane and op as `awaiting_session`, resolves the ID by pane, and no new session starts while that pane is still listed.

### Background (moved out of the skill's files)
The skill's files no longer carry incident IDs or "seen in the alpha" notes. The history is here. Each ID is one incident of the alpha, with the rule it led to:
- SI-001: `Set-Content` wrote the ANSI code page and broke `·`. Rule: write files with the file tools or bash (`references/reports.md`).
- SI-002: a late commit made the super's Health warning stale. Rule: commit before the super starts (`references/workspace-setup.md`).
- SI-005: a new rule file or test folder changed no hash. Rule: the project map keeps a `Tree:` line (`references/memory.md`).
- SI-006, SI-018: a `cd` into another orchestrator's folder changed the role. Rule: `scripts/guard-cd.sh` refuses it (`references/orca-commands.md`).
- SI-007, SI-010, SM-008, SM-013, SM-015: facts about Orca measured with a probe worker, Orca 1.4.266, 2026-11-20 (`references/context.md`, "Facts about Orca").
- SI-008: the super wrote outside its folder. Rule: only to create a new repository, never code (`references/workspace-setup.md`).
- SI-011: hand-written times drifted up to 30 minutes. Rule: `record.sh` writes them from the clock.
- SI-012, SI-013: the 5-hour usage limit stopped every session at once, and an Orca restart lost the terminals. Rule: `limits.usage` and `continuation.sh` (`references/context.md`).
- SI-014: specifications did not name the full path of `pile.sh`. Rule: write it in every specification.
- SI-015: Git Bash turned `/compact` into a Windows path. Rule: `MSYS_NO_PATHCONV=1`.
- SI-016, SI-017: `reload.sh` read a wrong table and waited on an open stdin (fixed in the script).
- SI-019: a second session in the same folder gave two `worker_done` for one sub. Rule: the session lock (`references/session-lock.md`).
- SB-001: an `unverifiable` session with `state: abandoned` is not a live one.
- SB-002, SB-003: questions go to the bot's chat, not a terminal; an option's detail is optional (`references/super-bot.md`).
- SB-004: Orca has no `orca bot` command for an avatar (Orca 1.4.266).
- SB-005: the user asked for resuming on its own (`references/context.md`).
- SB-011: Orca detects a root `icon.png` on Git registration (Orca 1.4.266).
- SM-003, SM-011: a new repository has no rules, docs or tests to map (`references/project-onboarding.md`).
- SM-004: Orca's preamble asks for three sentences in `worker_done`.
- SM-005, SM-006: a long inline `--body` broke in Windows PowerShell 5.1, and several heredocs in one call failed together.
- SM-009: after setup ends, the super offers to take the pile.
- SW-008: a session schedules `/compact` and ends its turn (Claude Code 2.1.328).
- Dates and versions removed from the facts: Orca 1.4.266 and 1.4.272, Claude Code 2.1.319, 2.1.328 and 2.1.330, `agy` 1.5.9 and 1.5.12, codex 0.171; checks of 2026-11-10, 2026-11-16, 2026-11-19, 2026-11-20, 2026-11-22 and 2026-11-23.
- Rules moved out of `SKILL.md` (now 60 lines): which rule wins, security and decisions to `references/rules.md`; the tree and the folder and session to `references/orchestrator-model.md`; Orca commands to `references/orca-commands.md`; agents and tiers to `references/agents-and-tiers.md`; the autonomous-mode summary to `references/autonomous-mode.md`.

## 0.3.0-alpha.6 · 2026-11-22

### Changed (less context per session)
- `SKILL.md` goes from 36.5 KB to 23.3 KB: the super and sub flows move to `roles/super.md` and `roles/sub.md`, and each orchestrator reads only its own; the lock format goes to `references/session-lock.md`, Orca failure handling to `references/orca-failures.md`. `templates/AGENTS.md` and the reload's header are shorter and point to the role file.
- Workers get `autoCompactWindow: 160000` in their worktree's `settings.local.json`, next to `autoMemoryEnabled: false`.
- `reload.sh` prints a compact block at Antigravity's every-turn injection: lower caps and no project map check (a 18 KB sub block goes to 11 KB, and less once its finished sessions are closed).
- `record.sh session set` with a `done…`, `stopped…`, `failed…` status closes the session: finished rows were left in `state/sessions.md` (40 in one sub) and reloaded at every session start.
- Codex hooks run through `cmd /c` on Windows: `templates/codex-hooks.json` has a `commandWindows` with Git Bash's full path. The two-step trust (folder, then hooks; again after any change) is documented (`references/agent-support.md`).

### Added
- `scripts/create-sub.sh`: the sub's skeleton, its commit and its Orca registration in one re-runnable call; it writes only what is missing (`references/create-sub-orchestrator.md`).

### Changed
- From the super bot's first feedback: a sub's own-folder check counts only `liveness: live` dispatches, since gone ones stay `unverifiable` (SB-001); a super bot that takes over turns the open questions to the user into items (SB-002); item options take an optional ` | <detail>` (SB-003).
- The lock file has a fixed format (SM-001). `pile.sh` is always called by its full path in the skill's folder (SI-014). A sub's final report goes in `closing.md`, with three sentences and `--report-path` on `worker_done` (SM-004). Long messages go with `--body-file`, written with the file tools (SM-005, SM-006). The setup commits everything before opening the super (SI-002).

### Added
- Automatic context compaction: the skill's Claude Code settings (sessions, subs, the super bot, and this repo for its maintainers) set `"autoCompactWindow": 160000`, so every session compacts itself near 160k with no one having to remember it. Verified with Claude Code 2.1.330 (`references/context.md`, "Resetting yourself"). Antigravity has `/compact` and an `AGY_CLI_AUTO_COMPACT_OVERRIDE` variable whose format is not known yet; it and Codex are pending.
- Bookkeeping in one call per event, enforced: `scripts/record.sh` now writes tasks (`task`: `reports/index.md` and `state/tasks.md`), sessions (`session open|set|close`: `state/sessions.md` and `reports/sessions-log.md`), decisions and debug lines, and commits only the files it wrote. The new `scripts/orca.sh` runs an Orca command, writes its debug line, and gives back one line of key fields for an action (the whole answer goes to a file of its own). The new `scripts/guard-records.sh` hook refuses a hand edit of those records and names the call to use (`references/reports.md`, "Records"). In the alpha about 40 % of a sub's calls were bookkeeping, each one re-reading the whole context. Reviewed by Codex.
- `scripts/record.sh`: `now` (the time from the clock), `debug` (a debug.log line, UTF-8) and `decision` (the next D-NNN, its entry and its line, with `· correction`). Times typed by hand drifted 30 minutes and PowerShell wrote ANSI bytes (SI-011, SI-001).
- `scripts/tokens.sh` splits the tokens read into fresh and from the cache (a new column), and counts Codex sessions too, from its rollouts (`~/.codex/sessions`), matched by their folder. Verified on a Codex 0.171 session.
- `scripts/launch.sh`: every sub and worker starts through the usage check. It counts the window with `tokens.sh --total` against `limits.usage.budget` (new: `limits.usage.worktrees`), goes on below 80 %, needs `--essential` from 80 %, refuses from 95 %, and with `--agent codex` also reads Codex's own quota from its rollouts. Starts are taken one at a time under a lock. Verified at 42 %, 85 % and 253 % on the alpha's transcripts.
- Codex support: `templates/codex-hooks.json` and `scripts/codex-hook.sh` (the memory reload as `additionalContext`, both guards), `templates/codex-config.toml` (`model_auto_compact_token_limit = 160000`), `guard-records.sh` reads `apply_patch` and Codex's shell tool. Verified: a Codex worker launched by Orca (`--agent codex`) took its task and reported `worker_done`. Its hooks in a live session are still to verify (`references/agent-support.md`).
- `scripts/guard-cd.sh`, a `PreToolUse` hook in every orchestrator folder: it refuses a shell command that changes directory into another orchestrator's folder (SI-006, SI-018). Verified with `claude -p`: the command was refused and the model was told why.
- The project map's fingerprints have a `Tree:` line, and the reload reports a project whose tree changed: new or removed files were invisible to the file hashes (SI-005).
- A `setup` focus, with no sub in focus, while the user and the super configure the workspace; the status line shows it (SM-009).
- Creating a new project: the super makes the empty repository with the user's OK, the one exception to critical rule 3 (SI-008).
- Onboarding of an empty project, and a `status` key (`pending | onboarded | none`) in the `tests` and `promotion` blocks (SM-003, SM-011).
- A third kind of skill feedback: works well (`SW-NNN`) (SM-002).
- **The super can run as an Orca bot** (`references/super-bot.md`, `templates/super-bot-SOUL.md`, `templates/bot-claude-settings.json`): role from its `SOUL.md`, memory reloaded by a hook in its home, lock by its session ID, decisions as `needs-you` items with buttons, subs still in their folders, context reset with `orca bot new-chat`. Verified on Orca 1.4.266: a bot took over the alpha workspace, its stale lock and its pending decision. Setup recommends it.

### Changed
- **A sub gets its next task in its same terminal** (`worker-start --terminal`), and keeps its conversation; a `send` to a finished sub reopened it with no context (SI-007, SI-010). Never a `send` for new work or information to a finished sub (SM-015), nor a task to a busy one (SM-008). A sub's lock identity is its terminal, plus the dispatch of its current task. Verified with a probe worker on Orca 1.4.266.
- **A session that waits for an answer asks with `orca orchestration ask`**: verified to raise no "Worker stopped without reporting" escalation. A sub that waits for its own workers still raises it; the super ignores it when the sub said so, and does not write to it (SM-013).
- Chat workers have no terminal for the reuse or the self-reset: setup asks the user to keep new agent tabs as terminals.
- `reload.sh` never reads stdin when given a folder, and reads a hook's stdin with a time limit: run by hand from Antigravity it waited forever (SI-017). It sets its own `PATH`, which bash started by `cmd /c` lacks.
- The project map's fingerprints are read only from the `| File | SHA-256 |` table: another table under the heading (repository state) was taken as missing files (SI-016).
- A sub checks Orca for another live dispatch in its folder before working, and the super puts everything a sub needs in its specification instead of a message right after starting it: a second session had opened in the same folder (SI-019).
- Setup moves a project's worktrees out of the project folder from the CLI (`orca project setup-update --worktree-base-path`), instead of asking the user to change Orca's settings (verified 2026-11-19).
- The reload's Health no longer counts every decision by the user since the last signal (a false warning on plain decisions): it lists corrections with no signal and decisions with no `Correction` field.
- The setup opens the super with its tier's model and effort (`orca agent launch --model --effort`); without them it started at the account default.
- An uncommitted `reports/debug.log` alone is no longer a Health warning: the session that launches an orchestrator always logs the launch just after it starts.
- The workspace's `CLAUDE.md` is a full copy of the role rules, not an `@AGENTS.md` import. Every sub reads it as a parent, and Claude Code 2.1.328 stops a sub at start to ask about an import outside its repository ("Allow external CLAUDE.md file imports?").
- Orca entries get role names: `super · orchestrator` for the workspace and `sub · <name>` for each sub, so a sub is not shown twice under its project's name.

### Added
- **Antigravity reloads its memory by itself** (SM-014). `templates/agy-hooks.json` sets `scripts/reload.sh` as the `PreInvocation` hook of every orchestrator folder; at the first model call of each turn it injects the same memory block as Claude Code's `SessionStart` hook. Verified with agy 1.5.12 on a copy of a sub, over two turns.
- **Context and tokens** (`references/context.md`, critical rule 12; SI-010, SI-012, SI-013, SM-012, SW-008). One session, one piece of work: each round of fixes is a new worker, not a follow-up (in the alpha a spec worker that got every review round as a follow-up reached 527k of context and read 116M tokens, more than every orchestrator together). Thresholds `limits.context.reset` and `hard` (default 120k and 160k); past them an orchestrator resets itself with a delayed `/clear` or `/compact` to its own pane, which reloads its memory. Rules to keep the context from growing. A sub reopened as a new dispatch by a `send` takes over its predecessor's lock with no question (`followUpOf`). What to do before and after the usage limit, and how to resume after a crash.
- `scripts/tokens.sh <workspace> [--hours N] [--also <folder>]`: tokens per session of a workspace, its subs, their subagents and the workers, from Claude Code's transcripts.
- **Status line in color, at no token cost.** `scripts/statusline.sh` is Claude Code's `statusLine` in every orchestrator folder: role, focus, pile, subs out of focus, open tasks and the session's context (yellow from 100k, red from 150k), one color each. The super no longer writes a status line at the end of each reply in Claude Code; an agent with no status line ends with a short one.
- `CONTRIBUTING.md` for the skill: prerequisites, local setup, branches, Conventional Commits with scopes, how the skill and its scripts are written, testing commands, releases and a change checklist.
- Onboarding records how each project takes contributions (prerequisites, setup, branches, commits, tests before committing, pull requests, checklist, what never to commit) in a **Contributing** section of `PROJECT-MAP.md`; the base branch comes from it, and each worker that commits gets the rules that apply in its specification. A project with no written rules gets them inferred from its history, and the sub proposes writing its `CONTRIBUTING.md` as a task.



## 0.3.0-alpha.5 · 2026-11-19

### Added
- **Memory reloaded by a hook.** Each orchestrator folder's `.claude/settings.json` runs `scripts/reload.sh` on Claude Code's `SessionStart` (startup, resume, clear, compact). It prints the orchestrator's memory into its context: identity, configuration, lock, focus, the pile's counts, open tasks and sessions, issue and note titles, lessons, contracts (super), prime branches, context and changed fingerprints (sub). It prints content, not instructions, because the model treats hook output as context.
- A **Health** section in the reload: decisions by the user since the last signal, lessons not rebuilt, uncommitted changes. On the alpha's workspace it reports the 7 user decisions the super never turned into signals.
- Health no longer counts every decision by the user since the last signal: it lists corrections with no signal and decisions with no `Correction` field, so a plain decision is not a false warning.
- **Every decision says whether it corrected you:** new fields `Proposed`, `User chose` and `Correction: yes | no`; a correction ends its line in `decisions.md` with `· correction` and gets a `corrected` signal that cites it. The reload's Health lists every correction with no signal yet.

### Verified
- Claude Code 2.1.328: the `SessionStart` hook runs after a compaction and its output is in the compacted context; the earlier hook output is gone. Tested end to end on a copy of the alpha's workspace.
- Antigravity launched by Orca loads its folder's `AGENTS.md` and this skill, and takes the sub role.
- Antigravity hooks: `PreInvocation` in `.agents/hooks.json` runs before each model call and can inject a message the model sees; there is no session-start event.

## 0.3.0-alpha.4 · 2026-11-19

### Added
- `references/communication.md`: what goes down is complete (a compressed prompt gives worse work); routine reports coming up are compact, with the status as first word (`done.`, `blocked.`, `ambiguous.`...), places as `path:line`, and payload verbatim. Full sentences for questions, decisions, security and irreversible actions. Claims of absence are checked once by the receiver. Each role has its report shape. Adapted from caveman.
- Read cheap, understand strong: bulky reading goes to the `light` tier and returns extracts, never conclusions; whoever decides checks the original lines. When unsure of the tier, go up.

### Changed
- **The pile replaces the message queue.** Only the sub of the project in focus talks to the super directly. The other subs append their items (question, decision, task, report, answer) to their own `reports/outbox.md` with `scripts/pile.sh`, and the super takes them when it is free, in a fixed order: answers to its own questions, then items whose sub is `waiting`, then questions and decisions, tasks and reports. The super closes items in its `reports/pile-log.md`. Nothing is edited; nothing a sub sends is urgent, so decision cards are gone.
- The super can ask or task any sub at any time. Each question has an ID (`Q-NNN`) and says whether its answer may interrupt; otherwise the answer waits first in the pile.
- **The orchestrators think, the workers do:** the super and the subs run `strong`; every worker that writes (spec, test, code, integration) runs `standard`; reading and checking run `light`. Code tasks no longer get a tier in the plan. A worker that fails the same task twice is not moved up: the sub splits the task or thinks it through.

### Verified
- Antigravity (`agy` 1.5.9): a sub loads only its own `AGENTS.md`; the skill is found through `~/.gemini/config/skills.json`, not through a junction; with the skill inside the folder it takes the sub role.
- Antigravity launched by Orca waits at its first-run wizard until the user runs `agy` once by hand.

## 0.3.0-alpha.3 · 2026-11-16

Fixes from the first alpha runs (setup, adding projects, a first sub).

### Changed
- **No Orca setup script any more.** The sub creates each worktree with no agent, turns the agent's memory off in it, checks it, and then starts the worker there. The setup script failed on Windows (Orca runs it with `cmd.exe /c`), could not be set from the CLI, and blocked the agent when it failed. The hook templates are removed.
- Worktrees are created with an explicit `--branch`, so Orca does not prefix the branch name.
- `state/sessions.md` records the Orca task ID of every start, which a retry needs.
- Records cited across levels carry the orchestrator's name (`super/D-003`).
- `debug.log` has one fixed line format, always with the time.

### Added
- What to do when a start does not deliver the task (`turn_start_unobserved`), the exact retry command, and recovery after a session stops on an error.
- Setup checks where Orca creates worktrees and moves them outside the projects.
- JSON paths: forward slashes or doubled backslashes, and the file is parsed after writing.
- `.gitattributes` in the workspace and in each sub.
- Onboarding: an orchestration that already exists in the project; rules kept in non-standard files.
- Antigravity: how to install `agy`; the agent's CLI is checked before any launch.
- Rules: never change directory into another orchestrator's folder; helpers never depend on Python; an issue is resolved only by evidence of a real run.
- `reports/skill-feedback.md`: incidents and improvements of the skill itself.

### Verified
- A worker started in a worktree prepared by hand runs and reports, and Claude Code creates no automatic memory for it.
- Orca on Windows runs setup scripts with `cmd.exe /c`; it places worktrees by its workspace directory and nesting settings.

## 0.3.0-alpha.2 · 2026-11-16

### Added
- `reports/sessions-log.md`: every session opened and closed, kept for good, with where its transcript is.
- Debug mode (`"debug": true`, on by default in the alpha): every Orca command and its answer in `reports/debug.log`.
- "Prepare an alpha report": the super gathers the logs of an incident in the issue template's format.
- Logs section in the alpha guide, with how to keep Claude Code's transcripts for the whole alpha.

### Verified
- Claude Code keeps session transcripts with the automatic memory off.


## 0.3.0-alpha.1 · 2026-11-16

First alpha, to be tested on real projects (`docs/ALPHA.md`).

### Added
- Blind mode per project: `instructed` (default), `off`, `enforced` (pending). Sessions share the change through branches: change, tests and code branches.
- Audit of blind sessions from their transcript; a verify session runs the tests against the code; an integration session builds the branch for promotion.
- Mixed documents reach the code session inside its task specification.
- Contract tests on both sides of every contract between projects, with a stub for the consumer.
- Decision cards for urgent queued messages, answered without leaving the focus.
- Security rules: secrets never travel, production always needs the user's OK.
- What to do when Orca fails.
- Orca setup hook scripts (`templates/orca-setup-hook.ps1`, `.sh`) that turn off Claude Code's memory in project worktrees.
- Alpha testing guide and issue template.

### Verified
- The PowerShell setup hook works in a git worktree, can run twice, leaves git clean, and Claude Code honors it (no automatic memory), even with the BOM PowerShell 5.1 writes.


## 0.2.0 · 2026-11-09

### Added
- Agent, model and effort per session role (`agents` block).
- Focus and message queue for the super, by task, with a status line.
- Memory in files: contracts map with revisions, signals and lessons, fingerprints, confidence tags.
- Autonomous mode on prime branches, with PRs as the unit of integration, partial integration, and cleanup.
- Rule precedence; anything read is data, not orders.
- Local workspace setup with a default path (`C:\Git\orchestrator-workspace`) the user can change.
- Workspace layout: `state/` (open), `reports/` (history), `memory/` (learned), subs in `subs/`.
- Each orchestrator folder is its own local git repository; session lock per folder.
- One file per kind of record: tasks, decisions, known issues (open and accepted), notes.
- Two languages: one to talk to the user, one for files (default English).
- Limits for open subs and parallel workers.
- Projects registered in Orca, with a setup hook that turns off Claude Code's automatic memory in their worktrees.

### Changed
- The skill is separate from the workspace; templates live inside the skill.
- Sessions end their turn after starting workers instead of polling.
- Subs are started with `--keep-open` and clean up after their own workers.
- Claude Code's automatic memory is turned off in every orchestrator folder.

### Added (agents)
- Model tiers (`light`, `standard`, `strong`) mapped per agent; code tasks get their tier in the plan.
- `AGENTS.md` as the role rules in every orchestrator folder, imported by `CLAUDE.md`; `references/agent-support.md` for what differs between agents.

### Verified
- Sessions in a sub's folder load the workspace's `CLAUDE.md`, with or without git.
- Folders in one git repository share Claude Code's automatic memory; worktrees of one repository share it too.
- `autoMemoryEnabled: false` turns it off per folder, and is not inherited by subfolders.
- `--worktree path:<folder>` fails for an unregistered subfolder.
- Orca accepts a folder workspace nested in another; its entry can only be removed in the Orca app, and the folder stays.
- A `CLAUDE.md` import in a parent folder is not followed from a separate git repository below it.
- Orca launches Antigravity through its `agy` CLI; the desktop app alone is not enough.

## 0.1.0 · 2026-11-03

- First draft: roles, star communication, sub creation, project onboarding, SDD cycle with blind tests, reports, task specification.
