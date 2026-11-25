# Context and tokens

Every call of a session re-reads its whole context. A session at 200k tokens pays 200k on every step, even to write one log line. What costs is not what a session writes but how long its context grows and how many calls it makes on it.

Measured with `scripts/tokens.sh`, before its counting fix (see "Measure", below): these figures count some calls more than once and are 1.5 to 3 times too high.

| Session | Calls | Context reached | Read in total |
|---|---:|---:|---:|
| A spec worker that got every round of review fixes as a follow-up | 377 | 527k | 116M |
| The super, one session for the whole day | 393 | 246k | 50M |
| A sub, one session across several tasks | 173 | 240k | 26M |
| A light reader (subagent) | ~45 | ~65k | ~2.5M |

A session starts at about 50k (the agent's system prompt and tools, `SKILL.md`, the reload block) before doing anything. The 5-hour usage limit stopped every session at once.

## The rules

1. **One session, one piece of work.** A session's context only grows. Start a fresh session for each new piece of work instead of sending it to a session that has done another: the files, the branch and the reports carry everything a new session needs.
   - **Workers:** a small fix after a review goes to the worker that wrote the code, if it was opened with `--keep-open` and its context is still small; otherwise it is a **new worker** in the same worktree, with the findings in its specification (a path to the review report). `references/sdd-cycle.md`, "Fix rounds", has the steps.
   - **Subs:** each new task goes to the sub's same session ("Giving a sub its next task"), and the sub resets itself at the end of a task once its context is past `reset`.
   - **The super:** it resets itself at each task boundary and whenever the context passes the threshold.
2. **Thresholds** (`limits.context` in `.orchestrator.json`; defaults below). The status line shows each session's context, yellow from `reset` and red from `hard` (`scripts/statusline.sh`).
   - Past `reset` (default 120000): reset at the next boundary (the end of a task, a step of the cycle, or an answer to the user).
   - Past `hard` (default 160000): reset now. Write down where you are first.
   - A worker past `hard` is not left running: its sub stops it at its next report, records where it got to, and starts a new worker on the rest. If one task needs more, split it (`sdd-cycle.md`).
3. **Keep the context from growing:**
   - Never read bulk yourself (pages, logs, transcripts, long Orca answers): a `light` reader does, and gives back extracts (`references/agents-and-tiers.md`, "Read cheap, understand strong").
   - Run Orca through `scripts/orca.sh`: a successful action gives back one line of key fields instead of the whole JSON (a failed one prints the whole answer), and its debug line is written in the same call.
   - Load `SKILL.md` and only the reference the current step needs; the reload block already gives your state.
   - **Bookkeeping in one call.** During a task, queue each record with `record.sh --queue` (task, session, decision, debug): one line in `state/pending-records`, nothing else written, no commit, and the file survives a crash. A queued decision still prints its D-NNN, to cite at once. At the task's end, `record.sh flush <folder>` writes them all where they belong, with the time each was queued, in one commit. A record that must be seen at once by someone else (a session the super reads, a decision the user asked for now) is written directly with `record.sh <command>`, which also commits. A hook refuses hand edits of the records and of the queue (`reports.md`, "Records"). Measured: 8–11 separate `record.sh` calls per sub per task, each one a turn that re-reads the whole context.
   - **Read in one call.** When a step needs several files, read them all in one call (`cat a b c`, or one `sed -n` per file in one command), not one call each.
   - **Long output** (idea from Headroom). Pipe a long build, test run or diff through `scripts/squeeze.sh` (`<command> 2>&1 | bash <skill folder>/scripts/squeeze.sh [--diff]; echo "exit: ${PIPESTATUS[0]}"`): it keeps the errors, failures, stack traces, summary lines and each warning once, saves the whole output (in `${TMPDIR:-/tmp}/orchestrator-out` unless you pass `--out`, outside the worktree) and prints its path, so you read more only where the excerpt is not enough. Output of 80 lines or fewer passes through. Never squeeze search output (`grep`, `find`): every line is a result. Squeeze only new output, never what is already in your context: changing what is there breaks the prompt cache, which costs more than it saves. A specification gives paths and excerpts, never a pasted log.
4. **Measure.** `scripts/tokens.sh <workspace> [--hours N] [--also <worktrees folder>]` prints one row per session (calls, context now and at most, tokens read, the share read from the cache, output) for the last N hours (default 5, the usage window; files not written in that time are skipped), Claude Code, Codex and Antigravity sessions alike (Antigravity only where `history.jsonl` ties the conversation to its folder; "Gaps" below). It counts the workspace, its subs (`<workspace>-subs-*`, never another sibling such as `<workspace>-old`) and each `--also` folder with every folder under it (the workers' worktrees). It counts one call per `requestId` (else `message.id`), the last line winning, across all of a session label's files, and it skips the `toolUseResult` lines that carry a subagent's totals. The super runs it at the end of each task and when the user asks, and adds it to `reports/token-usage.md` as a snapshot with what drove the cost. A low cache share means the context keeps changing at its start, which costs more than its size says.

## Resetting yourself

**Automatic, in Claude Code.** The skill's settings (`templates/claude-settings.json`, `templates/bot-claude-settings.json`) set `"autoCompactWindow": 160000`: Claude Code compacts the conversation by itself as the context nears that size, in terminals and in a bot's chat alike, and the `SessionStart` hook reloads the memory after it. Nobody has to remember it. Verified (Claude Code 2.1.330, 2026-11-22): a session with the window at 100000 compacted itself three times while reading files (`compact_boundary`, `trigger: auto`, at 66k–140k). The minimum is 100000; it only lowers a larger window. It is a ceiling, not the rule: the compact at each task's end below keeps the context far lower.

**At each task's end: flush, then compact.** This is the rule, not an option. Measured: two subs ran at 80–126k for a whole working day, about 110 calls each, because nobody compacted between tasks; every call re-reads the whole context, so the bill is calls × context. A fresh session costs ~50k to reload, so the user chose `/compact` at each task's end over a reset by size.
1. Close the task: report it, then `record.sh flush <folder>` (one call, one commit; it names any record it could not write).
2. If you are a sub, run `cleanup.sh <folder>` and then `cleanup.sh <folder> --apply` for the safe list. Show the user the approval list (`roles/sub.md`, step 5).
3. `/compact`, scheduled as in "How to type it" below. The `PreCompact` hook (`scripts/precompact.sh`, in the skill's settings) flushes again first, so a compact that Claude Code starts on its own mid-task, or a flush you forgot, loses no record.
4. After the compact, the reload block gives your state. Read everything the next step needs in **one** call, not file by file.

**Other agents:**
- Antigravity (agy 1.5.12) compacts by itself too, has `/compact`, and lets you choose the size of the context window. Its program reads an environment variable `AGY_CLI_AUTO_COMPACT_OVERRIDE`. Its format is not known yet, and a test is pending until the Gemini quota is back.
- Codex: `model_auto_compact_token_limit = 160000` in the folder's `.codex/config.toml` (`templates/codex-config.toml`); it also has `/compact`. Found in the program, to verify in a session.

Memory is in files, so a reset loses nothing that was written down. In Claude Code, `/clear` empties the conversation and `/compact` replaces it with a summary; both run the `SessionStart` hook, which prints the memory back (`memory.md`).

- **`/compact`** at each task's end (above), and in the middle of a task past `hard`: the summary keeps the thread of the conversation.
- **`/clear`** only when the user asks for it or the summary itself has gone wrong: it reloads from the files alone (~50k).

**How to type it.** Only the session itself can type into its own pane, and only while it is idle (Orca: "never type into another agent's input"). So the session schedules the command and ends its turn:

1. Write everything down: state, the task's next step, open questions. `record.sh flush <folder>`, then commit anything else.
2. Find your terminal: `orca terminal show --json` (`term_…`).
3. Start in the background, then end your turn at once with one line ("Resetting my context: everything is in my files."):

   ```bash
   bash "{skill folder}/scripts/orca.sh" "{your folder}" terminal wait --terminal "<your term_…>" --for tui-idle --timeout-ms 600000 && bash "{skill folder}/scripts/orca.sh" "{your folder}" terminal send --terminal "<your term_…>" --text "/compact" --enter --wait-submit 20
   ```

   - `orca.sh` sets `MSYS_NO_PATHCONV=1` for you; without it, Git Bash turns `/compact` into `C:/Program Files/Git/compact`.
   - `terminal wait --for tui-idle` returns when the pane is idle again, so the command is typed only after your turn has ended (a command typed while the turn runs arrives as a message, not as a command). No fixed `sleep`: a long final message, the hooks or the status line can outlast any delay. If the wait times out, do not send: the session is still busy.
   - For `/clear`, Orca answers `input_accepted` with "no turn start was observed": a local command starts no model turn. That is expected, not a failure.
4. After the reset the session is idle: the next message (the user's, the super's) wakes it with its memory reloaded. A sub resets itself only when its task is reported and it has nothing running, so nothing waits on it.

Other agents:
- Codex has `/compact` and a `PreCompact` hook event in its program; `templates/codex-hooks.json` runs the same flush through `codex-hook.sh precompact`. Not yet seen to fire in a session: flush by hand before `/compact` until it is.
- Antigravity has `/compact` but no compact hook event (agy 1.5.12 lists PreInvocation, PostInvocation, PreToolUse, PostToolUse, SessionStart, Stop). Always run `record.sh flush <folder>` yourself before `/compact`; after an automatic compact, the reload block's Health names any record still queued. It has no `/clear` verified yet: end its session and start a new one in the same folder (`create-sub-orchestrator.md`, step 5).

## Giving a sub its next task

Facts about Orca:
- **An independent sub (no Dispatch) gets its next task by mail to its session:** `orca orchestration send --to "orca_session_id:{id}" --type dispatch --subject "[{task ID}] {title}" --body-file "{spec file}"`, once it has reported the previous one (`communication.md`, "Messages to subs"). It keeps its conversation, there is no new Dispatch or Task ID to record, and no `launch.sh` start is involved, so the usage check does not run for it; it runs when the sub itself starts a worker. If Orca refuses the mail to a terminal agent's session ID (`session_caller_terminal_agent`), send it to the same pane's terminal handle. `session.sh alive <id>` says whether the session is still listed; a listed session in state `done` is idle, not closed.


- **The next task goes to the same terminal**, once the sub has reported `worker_done` for the previous one:

  ```
  bash "{skill folder}/scripts/launch.sh" "{your folder}" --spec-file "{spec file}" --task-title "{task ID}" --terminal "{the sub's term_…}"
  ```

  Run it through `launch.sh` (step 1 of "When the usage limit stops everything"), with `--provider <the sub's agent>` when it is not Claude: with no `--agent`, that is how the start is checked against the right limit.

  The sub keeps its conversation (the probe recalled a word from the task before), its terminal stays retained, and the start gets a **new dispatch and Orca task ID**: record them in `state/sessions.md`. Omit `--agent`, `--model`, `--effort` and `--worktree`: it runs where the terminal is. The handle is the `terminal` of the sub's first start receipt. Before `autoReleaseAt` this also cancels an automatic release; a sub started with `--keep-open` has none.
- See communication.md, Messages to subs.
- **A session waiting for an answer asks with `orca orchestration ask`** and ends its turn: the coordinator gets a `question`, no "Worker stopped without reporting" escalation is raised, and the reply wakes the session (verified). A sub that ends its turn while waiting for its own workers still raises that escalation. The super checks the sub's last report: if it said it waits for its workers, the super does nothing and ends its turn, without writing to the sub (a message re-arms the escalation).
- **Its context:** each task adds to the sub's conversation. Past `limits.context.reset`, the sub resets itself at the end of its task (above) before the next one is given.
- **An independent sub's identity is its session ID** (`orca_session_id:<id>`, lock kind `agent session`), which stays the same across tasks and `/clear`; there is no per-task dispatch to record. **An older sub's identity is its terminal**, which stays the same across tasks and `/clear`; the dispatch changes with every task. The sub writes both in its lock, and a lock with its own terminal is its own. A new session of the sub, in another terminal, checks the old lock as usual: a `followUpOf` predecessor whose dispatch is settled is gone, and the lock is replaced with no question.

**Chat workers.** Whether a worker runs as a chat or as a terminal follows the user's own Orca setting for new agent tabs; `worker-start` has no flag for it. A chat worker has no terminal, and the reuse and the self-reset above need one. At setup, ask the user to keep new agent tabs as terminals, and check the `terminal` field of each start receipt. With a chat sub, end its session at the end of each task and start a new one in its folder. An independent sub is started with `orca agent launch --surface terminal`, so it is always a terminal.

## When the usage limit stops everything

The usage limit stops every session of the agent at once. Claude Code says so ("limit reached", "continuing automatically at …"), and an Orca restart in the meantime can lose every terminal.

1. **Before it: the usage check.** `limits.usage` in the super's `.orchestrator.json` sets the window, a budget of tokens read in it, and the workers' worktrees folder: `{ "window_hours": 5, "budget": <tokens>, "worktrees": "<folder>" }`. Nobody publishes the plan's limit in tokens: the user sets the budget from experience (in the alpha, the 5-hour limit of a Claude plan came at about 30M tokens read, counted before the `tokens.sh` fix: it counted too much, by 1.5 to 3 times, so check the budget again; one live check read 25.7M before the fix and 13.8M after, in the same window), and `null` turns the check off. Every orchestrator, super or sub, starts its subs and workers through the check, never with a bare `worker-start` or `orca agent launch`:

   ```bash
   bash "{skill folder}/scripts/launch.sh" "{your folder}" [--essential] [--no-resume] [--provider "{P}"] "{worker-start arguments...}"

   An independent sub (`orca agent launch`, no Dispatch) goes through the same check with `--independent` and only the arguments `--agent`, `--worktree`, `--spec-file` or `--prompt`, `--model` and `--effort`: `launch.sh "{your folder}" --independent [--essential] [--no-resume] --agent "{A}" --worktree "path:{sub folder}" --spec-file "{file}"`. Any `worker-start`-only flag is refused with exit 2. A refusal queues the line with `--independent` kept, so the automatic resume replays an independent start.
   ```

   It finds the super's config, applies the steps below, and only then runs the start through `orca.sh` (exit 3 = refused, with the reason). Each provider has its own limit and its own reset, and a start is checked only against its own provider's, the `--agent` value: a Claude limit never blocks a Codex or Antigravity start, nor the other way round. A start with no `--agent` (the next task in an open sub's terminal) counts as Claude unless `--provider` names the sub's agent.
   - **Claude:** the budget (`tokens.sh --total` counts only Claude calls), and Claude's own 5-hour (short) and weekly (long) limits as the status line last saw them (`scripts/statusline.sh` writes them to `~/.claude/orchestrator-claude-limits`; a window whose reset has passed is skipped, and the 5-hour one is skipped when the file is older than 5 hours).
   - **Codex:** its own quota in its newest rollout of the last 5 hours: `rate_limits.primary` (short) and `rate_limits.secondary` (long), each with its reset.
   - **Antigravity:** its quota is not readable without a model turn (`quota.sh` has no model-free source), so the start goes on with a note, and a limit hit mid-work is handled as in step 2.
   - **Any other agent:** its quota is not readable here; the start goes on with a note, and a limit hit mid-work is handled as in step 2.
   - When `quota.sh` cannot read a source, `launch.sh` falls back to its last reading, `state/resume/<P>.last` ("Resuming on its own", step 1).

   A refused start prints `resume-at: <ISO time, UTC>` and queues itself for the automatic resume (below); `--no-resume` only prints the time. Starts are taken one at a time under a lock. Verified on the alpha's transcripts: 42 % went on, 85 % was refused without `--essential`, 253 % was refused.
   - below 80 % of the limit (the budget, or the provider's own): go on;
   - from 80 %: start nothing new that is not needed to finish the open step (`--essential`); tell the user once, with the table (`tokens.sh` without `--total`);
   - from 95 %: every orchestrator writes down where it is and commits (the next session will resume from that), and no session is started until the window turns.
2. **When a session reports the limit** (at a start or mid-work): start nothing new on that provider (the others go on). A start refused by `launch.sh` has already queued itself. For a task stopped mid-work, save it and schedule its one wake in one call, from the orchestrator that owns the task (the session itself if it can still run a command, otherwise the orchestrator that sees the stop):

   ```bash
   bash "{skill folder}/scripts/continuation.sh" hit "{your folder}" --task "{id}" --dispatch "{its dispatch}" --terminal "{its terminal}" --agent "{its agent}" [--model "{id}"] [--worktree "{selector}"] --step "{step}" --done "{what is done}" --next "{what is next}" -- "{the original worker-start arguments}"
   ```
   For an independent sub, replace `--dispatch` and `--terminal` with `--session "{orca_session_id}"` and put the independent launch arguments after `--` (the same ones `launch.sh --independent` takes, without the `--independent` flag itself): `continuation.sh hit "{your folder}" --task "{id}" --session "{id}" --agent "{its agent}" --step ... --done ... --next ... -- --agent "{A}" --worktree "path:{sub folder}" --spec-file "{file}"`.

   The original `worker-start` (or independent launch) arguments go after `--`; the checkpoint keeps them so a new session can start the same way. It writes the checkpoint to `state/continuation/<task>.tsv` in your folder (atomically, under a per-task lock) and takes the reset only from the agent's own source, through `scripts/quota.sh`: Claude's status-line `rate_limits` (`~/.claude/orchestrator-claude-limits`) and Codex's `rate_limits` (`resets_at`) in its newest rollout; Antigravity has no source, so its reset is always unknown. The wake is the latest reset of the windows at 95 % or more, plus 5 minutes, queued with `resume.sh` ("Resuming on its own"). When the source gives no reset (no limits file, no reset in the rollout, a limit not at 95 % in the reading, or Antigravity), it records `resets_at: unknown: <why>` and schedules nothing: never a guessed time. That task is then woken by the next orchestrator start, whose reload lists it under "Usage limit", or by the user. Record the checkpoint and the wake in `reports/sessions-log.md` and tell the user when it resumes, and whether another agent could take the work meanwhile (`agent-support.md`). When the task is finished, `continuation.sh done <your folder> <task>` clears its checkpoint and its pending wake.
3. **After a crash or restart, resume:**
   - The super takes over its own lock if its conversation came back in a new terminal: the old terminal is not listed any more.
   - For each sub with an open task: read its lock, `state/tasks.md` and its resume notes, check that its dispatch is gone (`worker-show`), and relaunch it on its open task (`create-sub-orchestrator.md`, step 5) with a specification that says "resume task <id> from your files".
   - Each sub does the same with its workers: a lost worker's worktree is kept if its branch has work, and a new worker continues it; otherwise it is removed (`orca worktree rm --force --delete-branch`).
   - Record what was lost and relaunched as a decision.


### Resuming on its own

When the limit stops a start or a session, the resume is scheduled by a script, so neither the user nor the super has to do it by hand. The numbered steps below follow the scripts, in this order: a refused start, the state it leaves, the automation, a stopped task, the wake, the run, the records that find a stopped worker, and what the woken session does.

1. **A start refused by `launch.sh`** (at 80 % of a short window without `--essential`, or from 95 %) prints `resume-at: <ISO time, UTC>` and queues its own command with `scripts/resume.sh --provider <its provider>`. The time is the latest reset of the refusing windows (Codex's `resets_at`, Claude's from the status line) plus 5 minutes. For the Claude token budget it is the oldest call of the window (`tokens.sh --oldest`) plus `window_hours`, plus 5 minutes.
   - **The gate, per kind of window.** A short window (Claude's 5-hour limit, Codex's primary, the token budget) is refused from 80 % unless `--essential`, and from 95 % always. A long window (Claude's weekly limit, Codex's secondary) only prints a note below 95 %, and is refused from 95 %.
   - **`state/resume/<P>.last`** keeps the last good reading of provider `<P>`. One line per kind, four tab-separated columns: the epoch of the reading, the percent used, the kind (`short` or `long`) and the reset (an epoch, or `-`). When `quota.sh` cannot read the limit, `launch.sh` uses the lines that are still current (a short one for 5 hours, a long one for 7 days, and a reset not yet passed).
   - **The backoff.** When a window is exhausted and gives no reset time, there is nothing to wait for. `launch.sh` then waits 30 minutes, then longer after each refusal, up to 4 hours (`state/resume/<P>.backoff` counts them). A start that goes through clears the count.
   - **When scheduling fails** (or with `--no-resume`), the start is not queued. `launch.sh` prints `reset-at: <ISO time> (not queued)` and exits 3. The same line comes from `resume.sh` (exit 1) and from `continuation.sh hit`. Nothing will run by itself then: someone must start again after that time.
2. **Where the state lives.** Each owner keeps its own, in `state/resume/` of its own folder (the super's or the sub's), one set of files per provider `<P>`:
   - `<P>.queue`: the commands to replay, one per line;
   - `<P>.automation`: the automation's id and time;
   - `<P>.orphans`: automation ids that could not be removed yet, retried at the next call;
   - `<P>.dead`, `<P>.reconcile`, `<P>.failures`: written by `--run` (step 6);
   - `<P>.last`, `<P>.backoff`, `<P>.quota`, `<P>.run.lock` and `.lock`: the readings, the counters and the locks.
   - **Migration.** The older layout (`state/resume-queue*.sh`, `state/.resume-automation*`, in the super's `state/`) moves by itself at the next `resume.sh` call: each queued line goes to the folder of the owner it names, or else to the super's.
   - The folders `state/resume/`, `state/.launch.lock/`, `state/launches/` and `state/continuation/` are in the `.gitignore` of every orchestrator.
3. **The automation (`resume.sh`).** It keeps one per owner and provider, at that provider's reset time:
   - it lists the automations in Orca first, and retries the orphans from earlier calls;
   - it adds the command to the queue (a line is never queued twice) and keeps the automation that exists, unless it is gone or set later than this call's time, then it replaces it with one at the earlier time;
   - it creates the automation and reads its id from `result.automation.id` of Orca's answer (the top-level `id` is the request's, not the automation's; Orca 1.4.272);
   - it prints `resume-at: <ISO time>` and `resume-automation: <id>`; record the id in `state/sessions.md`;
   - when scheduling fails it rolls back the new line, prints `reset-at: <ISO time> (not queued)` and exits 1;
   - the prompt is in English: `This session only runs: bash "<skill>/scripts/resume.sh" "<workspace>" --run <provider>. It does not take the folder's session lock, does no other work, and ends its turn after the command.`;
   - a session opened by this automation runs only `bash <skill>/scripts/resume.sh <folder> --run <provider>`, even when the folder's lock names a live owner: the replay holds its own lock. That session does not take the folder's lock and does nothing else;
   - for a super bot (`"bot": "<name>"` in `.orchestrator.json`) the run is `--bot <name> --runs-in chat --once --by <time>`; otherwise it is a Claude session (or the owner's agent) in the workspace, `--workspace path:<workspace> --workspace-mode existing --trigger "<min> <hour> <day> <month> *"`, plus `--reuse-session` when the tier has no model, or `--extra-agent-args="--model <id> [--effort <level>]"` (a fresh session, because Orca refuses the pair) when it has one. `--once` is for bots only. A cron with the day and the month runs once a year, so the run removes it first. Orca's `--reuse-session` reuses the previous session of that same automation, not the owner's own terminal (Orca 1.4.272). There is no `--precheck`: Orca picks the shell and it may lack Git Bash, and a skipped run would not come back for a year.
4. **A task stopped mid-work.** The owner (the session itself if it can still run a command, otherwise the orchestrator that sees the stop) saves it with `hit`, putting the original `worker-start` arguments after `--`:

   ```bash
   bash "{skill folder}/scripts/continuation.sh" hit "{owner folder}" --task "{id}" --dispatch "{its dispatch}" --terminal "{its terminal}" --agent "{its agent}" [--model "{id}"] [--worktree "{selector}"] --step "{step}" --done "{what is done}" --next "{what is next}" -- "{the original worker-start arguments}"
   ```

   - The arguments after `--` are kept in the checkpoint (`argv`), with the paths made absolute, so a new session can start the same way.
   - Its wake is one line in the same `resume.sh` queue: `bash <skill folder>/scripts/continuation.sh wake <owner folder> <task>`, at the source's reset plus 5 minutes. A task has at most one wake, however often `hit` runs.
   - A failed schedule is recorded in the checkpoint (`wake: failed: <why>`) and `hit` exits 1. The wake is queued only if `resume.sh` kept the line; the `reset-at: … (not queued)` output says when it did not. Then the next orchestrator start lists the task under "Usage limit", and the user or the owner runs `continuation.sh wake` after the reset.
   - Without a known reset there is no wake (`resets_at: unknown: <why>`). With an exhausted limit that gives no reset, the wake is set by the same backoff as in step 1.
5. **The wake**, `continuation.sh wake <owner folder> <task>`, under the task's lock (a second wake that finds the lock held says so and exits 0):
   - no checkpoint, or one already `resumed`: it only cleans up (its line and, when the queue is left empty, the automation);
   - Orca reports the dispatch's task completed or cancelled: it clears the checkpoint and the wake;
   - the limit is still at 95 % or more in its source: it rearms once, the same line at the new reset (under `--run`, through exit 3);
   - the dispatch is live and its terminal is still listed: it sends `Continue where you left off. Next: <next>.` to that terminal (`orchestration send --to <terminal handle>`), with no second session. The send counts only when Orca answers `ok: true` and does not say `follow_up`;
   - a failed `worker-show` or terminal list is never "gone": the wake stops with exit 1;
   - the dispatch is live but its terminal is gone: it stops and asks for reconciliation, never guessing;
   - the liveness is `unverifiable`: it asks for reconciliation, unless the terminal is gone and the dispatch's state is `abandoned`, `failed`, `cancelled` or `exited`, which counts as gone;
   - the dispatch is gone (a successful read): it starts at most one new session through `launch.sh` with the original arguments plus the specification "Resume task <id> from your files and the checkpoint." and the checkpoint (`state/continuation/<task>.resume-spec.md`), and records the new dispatch and terminal. A launch with no confirmed dispatch stops with exit 1 and needs reconciliation. A legacy checkpoint with no `argv` also needs reconciliation.
   - **An independent sub (the checkpoint names a `session`, no dispatch):** the wake checks `session.sh alive <id>` against `orca agent list`. Listed (a session in state `done` included): it mails the checkpoint (`--type dispatch`, subject `[<task>] continue`) to `orca_session_id:<id>`, and when Orca refuses mail to a terminal agent's session ID (`session_caller_terminal_agent`) it mails the same pane's terminal handle, with no second session; the mail counts only on `ok: true` and no `follow_up`. Absent from a complete list: it starts one new independent session through `launch.sh --independent` with the original arguments and the checkpoint as the specification, and records the new session ID and terminal. An unverifiable list is never "gone": the wake stops with exit 1 and asks for reconciliation, as does a mail that was not confirmed (status `resuming`).
6. **The run, `resume.sh <owner folder> --run <provider>`.** It removes that provider's automation and replays the queue in order.
   - **Allow-list.** It runs only `bash "<skill>/scripts/launch.sh" …` and `bash "<skill>/scripts/continuation.sh" wake …`. Any other line goes to `<P>.dead` as `not allowed`.
   - **Exit codes.** 0 the queue is done; 3 a command refused on quota and the next run is scheduled for the new time; 1 something is kept (see below).
   - **Each line has an outcome.** A command that exits 0 is removed from the queue before the next one starts. A quota refusal (exit 3 with a time) keeps the command at the head and schedules the next run. Another failure adds one to `<P>.failures`; the third failure moves the line to `<P>.dead`. A `launch.sh` line whose start may have happened (no receipt, or Orca's own failure) goes to `<P>.reconcile`, never back to the queue.
   - **In flight.** The head is marked `# resume-in-flight: ` before it runs. If the run stops there, a `launch.sh` line is moved to `<P>.reconcile` as `interrupted run`, and a `wake` line is replayed (a wake is safe to repeat).
   - **The backoff of the run.** When lines are kept with no time from a refusal, the next run is set 1800, then 3600, 7200 and 14400 seconds ahead (the counter `<P>.backoff`, shared with `launch.sh`).
   - **What it prints.** `rerun: <command>` and `exit: <code>` per line, then `attention: <file>` for each of `<P>.dead` and `<P>.reconcile` that has lines, and the summary `run: N done, N kept, N dead, N reconcile`. With nothing kept it adds `queue empty: …`.
   - **`--drop <command>…`** removes one queued command that is not in flight (`continuation.sh done` does it), and the automation with it when the queue is left empty.
   - **What the owner does with the files.** `<P>.dead` lists commands that will not run again (time, why, command): read them, fix the cause, and queue the command again by hand if it is still needed. `<P>.reconcile` lists starts that may already have happened: check Orca (`worker-list`, `terminal list`) and the worker's worktree, then start again by hand only if nothing is there, and delete the line either way. Then run `resume.sh <owner folder> --run <provider>` again.
   - When the queue is empty, resume the workspace as "After a crash or restart, resume" says and tell the user what was relaunched, what was refused again and what is in `.dead` or `.reconcile`.
   - A legacy `resume-queue*.sh.running` file may hold commands already dispatched. It is migrated as `<P>.queue.running` and needs the same check before replay. If an interrupted process left a lock directory, remove it only after confirming the owner and its command have stopped.

   Checked in the CLI help of Orca 1.4.272: `worker-start --retry-request` requires an earlier request ID, and `worker-show` requires a Dispatch ID. The queue has neither when replay is interrupted before the receipt arrives. `orca agent launch --retry-launch` takes the operation ID that the launch result carries: `launch.sh --independent` prints it and the command, and the reconciliation file keeps it when it was seen.
7. **Records of every start, and `scan`.** An independent start writes no `state/launches` record: its checkpoint comes from `hit --session`, and `scan` does not look for it. For a worker, `launch.sh` writes `state/launches/<dispatch>.argv` after each start: one `key TAB value` line each for `argv` (the original arguments, paths made absolute; after an unknown-model retry, the arguments of the retry, with no `--model` and no `--effort`), `dispatch`, `terminal`, `agent`, `model`, `name` and `started`. A failed write is reported and never changes the exit code.
   - `continuation.sh scan <owner folder>` finds a worker that stopped on a usage limit without calling `hit`. For each `.argv` with no checkpoint it reads the worker (`worker-show`); a completed task deletes the record. When the worker is not busy it reads the last 40 lines of its terminal and matches them against the limit message of its agent (`limit_patterns` in `continuation.sh`; claude, codex and antigravity only; **not verified live**, see `agent-support.md`). A match runs `hit` with the recorded `argv`, and `step`, `done` and `next` set to "unknown (found by scan)" and "continue the task from its spec and its last commit".
   - A worker that ended with its terminal gone and no checkpoint is reported as `scan: <dispatch> ended without a checkpoint`, and its record is deleted. A failed read keeps the record for next time.
   - `reload.sh` runs `scan` in full mode only (not at a compaction, not in Antigravity's compact reload), and only when an `.argv` exists. Exit 1 means a `hit` failed.
8. **Where the woken session finds what to run.** The automation's message is the English prompt of step 3. What to run is printed by the memory reload (`scripts/reload.sh`, section "Usage limit"): each provider's queued commands with their automation time and the `resume.sh --run` command, the result of `scan`, and every checkpoint in `state/continuation/`. Per agent:
   - **Claude** (a new session from the cron automation): the SessionStart hook prints the reload at startup. Implemented, tested by fixture; not verified live.
   - **Claude bot** (the super bot's chat, `--once --by`): the message arrives in the bot's running conversation, which got the reload summary at its own start (it shows "Usage limit"). When the bot has run since, it reruns `reload.sh <workspace>` by hand when the prompt arrives (`super-bot.md`). Implemented, tested by fixture; not verified live.
   - **Codex**: `reload.sh` runs through `scripts/codex-hook.sh` at its session start (unchanged, so its hooks need no new trust). Implemented, tested by fixture; not verified live.
   - **Antigravity**: the PreInvocation hook prints the reload in compact mode at every user turn, the "Usage limit" section included. Implemented, tested by fixture; not verified live.
9. **Sessions that survived** resume by themselves when the window turns (Claude Code continues the turn it was in): the resume only relaunches what is gone, and never starts a second session of a sub that is alive (`SKILL.md`, the lock check).

Checked with Orca 1.4.266: `resume.sh` created a bot automation with `--once --by`, kept it for a later time, replaced it for an earlier one, and `--run` removed it and reran the queue. Per provider (2026-11-23, Orca stubbed): separate queues and automations for claude, codex and antigravity, each kept, replaced and run on its own. To verify: that the automation fires at the minute and the bot's chat runs the resume as written. Mid-task continuation is **tested by fixture only** (`tests/quota-continuation.sh`, stubbed Orca, fake limits and rollouts): the checkpoint, the reset from each source, the unknown reset, overlapping wakes, an expired terminal, a rearm, a completed task and a failed schedule. Not verified live: that `send --to <terminal>` wakes a session stopped on its limit, and the exact `worker-show` liveness of such a session.

**Gaps, documented instead of guessed:** Claude's limits are only as fresh as the last status-line refresh of an orchestrator session, and only the token budget is checked when none has run; a Codex quota is read only from a rollout of the last 5 hours; Antigravity's quota is not readable without a model turn, so its starts are not checked before they run; `tokens.sh` counts an Antigravity conversation only when `history.jsonl` ties its ID to a folder; agents other than these three are not checked before start.

**Known limits:**
- Without a receipt, recovery by name alone is ambiguous between two owners with the same basename and provider.
- `reload.sh`'s manual wake hint leaves paths with spaces unquoted.
- Two `continuation.sh scan` runs at the same moment could both call `hit` for the same dispatch.
