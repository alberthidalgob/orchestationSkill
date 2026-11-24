# Context and tokens

Every call of a session re-reads its whole context. A session at 200k tokens pays 200k on every step, even to write one log line. What costs is not what a session writes but how long its context grows and how many calls it makes on it.

Seen in the alpha (2026-11-19, Claude Code 2.1.328, `scripts/tokens.sh`):

| Session | Calls | Context reached | Read in total |
|---|---:|---:|---:|
| A spec worker that got every round of review fixes as a follow-up | 377 | 527k | 116M |
| The super, one session for the whole day | 393 | 246k | 50M |
| A sub, one session across several tasks | 173 | 240k | 26M |
| A light reader (subagent) | ~45 | ~65k | ~2.5M |

A session starts at about 50k (the agent's system prompt and tools, `SKILL.md`, the reload block) before doing anything. The 5-hour usage limit stopped every session at once (SI-012, SI-013).

## The rules

1. **One session, one piece of work.** A session's context only grows. Start a fresh session for each new piece of work instead of sending it to a session that has done another: the files, the branch and the reports carry everything a new session needs.
   - **Workers:** each round of fixes after a review is a **new worker** in the same worktree, with the findings in its specification (a path to the review report), never a follow-up to the worker that wrote the first version. The follow-up is only for a short answer to that worker's own question.
   - **Subs:** each new task goes to the sub's same terminal ("Giving a sub its next task"), and the sub resets itself at the end of a task once its context is past `reset`.
   - **The super:** it resets itself at each task boundary and whenever the context passes the threshold.
2. **Thresholds** (`limits.context` in `.orchestrator.json`; defaults below). The status line shows each session's context, yellow from `reset` and red from `hard` (`scripts/statusline.sh`).
   - Past `reset` (default 120000): reset at the next boundary (the end of a task, a step of the cycle, or an answer to the user).
   - Past `hard` (default 160000): reset now. Write down where you are first.
   - A worker past `hard` is not left running: its sub stops it at its next report, records where it got to, and starts a new worker on the rest. If one task needs more, split it (`sdd-cycle.md`).
3. **Keep the context from growing:**
   - Never read bulk yourself (pages, logs, transcripts, long Orca answers): a `light` reader does, and gives back extracts (`SKILL.md`, "Read cheap, understand strong").
   - Run Orca through `scripts/orca.sh`: an action gives back one line of key fields instead of the whole JSON, and its debug line is written in the same call.
   - Load `SKILL.md` and only the reference the current step needs; the reload block already gives your state.
   - **Bookkeeping in one call.** During a task, queue each record with `record.sh --queue` (task, session, decision, debug): one line in `state/pending-records`, nothing else written, no commit, and the file survives a crash. A queued decision still prints its D-NNN, to cite at once. At the task's end, `record.sh flush <folder>` writes them all where they belong, with the time each was queued, in one commit. A record that must be seen at once by someone else (a session the super reads, a decision the user asked for now) is written directly with `record.sh <command>`, which also commits. A hook refuses hand edits of the records and of the queue (`reports.md`, "Records"). Measured (2026-11-23, `reports/setup/2026-11-23-sub-calls.md` in the workspace): 8–11 separate `record.sh` calls per sub per task, each one a turn that re-reads the whole context.
   - **Read in one call.** When a step needs several files, read them all in one call (`cat a b c`, or one `sed -n` per file in one command), not one call each.
   - **Long output** (idea from Headroom). Pipe a long build, test run or diff through `scripts/squeeze.sh` (`<command> 2>&1 | bash <skill folder>/scripts/squeeze.sh [--diff]; echo "exit: ${PIPESTATUS[0]}"`): it keeps the errors, failures, stack traces, summary lines and each warning once, saves the whole output and prints its path, so you read more only where the excerpt is not enough. Output of 80 lines or fewer passes through. Never squeeze search output (`grep`, `find`): every line is a result. Squeeze only new output, never what is already in your context: changing what is there breaks the prompt cache, which costs more than it saves. A specification gives paths and excerpts, never a pasted log.
4. **Measure.** `scripts/tokens.sh <workspace> [--hours N] [--also <worktrees folder>]` prints one row per session (calls, context now and at most, tokens read, the share read from the cache, output) for the last N hours (default 5, the usage window), Claude Code, Codex and Antigravity sessions alike (Antigravity only where `history.jsonl` ties the conversation to its folder; "Gaps" below). The super runs it at the end of each task and when the user asks, and adds it to `reports/token-usage.md` as a snapshot with what drove the cost. A low cache share means the context keeps changing at its start, which costs more than its size says.

## Resetting yourself

**Automatic, in Claude Code.** The skill's settings (`templates/claude-settings.json`, `templates/bot-claude-settings.json`) set `"autoCompactWindow": 160000`: Claude Code compacts the conversation by itself as the context nears that size, in terminals and in a bot's chat alike, and the `SessionStart` hook reloads the memory after it. Nobody has to remember it. Verified (Claude Code 2.1.330, 2026-11-22): a session with the window at 100000 compacted itself three times while reading files (`compact_boundary`, `trigger: auto`, at 66k–140k). The minimum is 100000; it only lowers a larger window. It is a ceiling, not the rule: the compact at each task's end below keeps the context far lower.

**At each task's end: flush, then compact.** This is the rule, not an option. Measured (2026-11-23, `reports/setup/2026-11-23-sub-calls.md`): two subs ran at 80–126k for a whole working day, about 110 calls each, because nobody compacted between tasks; every call re-reads the whole context, so the bill is calls × context. A fresh session costs ~50k to reload, so the user chose `/compact` at each task's end over a reset by size.
1. Close the task: report it, then `record.sh flush <folder>` (one call, one commit; it names any record it could not write).
2. If you are a sub, run `cleanup.sh <folder>` and then `cleanup.sh <folder> --apply` for the safe list. Show the user the approval list (`roles/sub.md`, step 5).
3. `/compact`, scheduled as in "How to type it" below. The `PreCompact` hook (`scripts/precompact.sh`, in the skill's settings) flushes again first, so a compact that Claude Code starts on its own mid-task, or a flush you forgot, loses no record.
4. After the compact, the reload block gives your state. Read everything the next step needs in **one** call, not file by file.

**Other agents:**
- Antigravity (agy 1.5.12) compacts by itself too, has `/compact`, and lets you choose the size of the context window. Its program reads an environment variable `AGY_CLI_AUTO_COMPACT_OVERRIDE` (found in the program on 2026-11-22). Its format is not known yet, and a test is pending until the Gemini quota is back.
- Codex: `model_auto_compact_token_limit = 160000` in the folder's `.codex/config.toml` (`templates/codex-config.toml`); it also has `/compact`. Found in the program, to verify in a session.

Memory is in files, so a reset loses nothing that was written down. In Claude Code, `/clear` empties the conversation and `/compact` replaces it with a summary; both run the `SessionStart` hook, which prints the memory back (`memory.md`).

- **`/compact`** at each task's end (above), and in the middle of a task past `hard`: the summary keeps the thread of the conversation.
- **`/clear`** only when the user asks for it or the summary itself has gone wrong: it reloads from the files alone (~50k).

**How to type it.** Only the session itself can type into its own pane, and only while it is idle (Orca: "never type into another agent's input"). So the session schedules the command and ends its turn (verified 2026-11-19, Claude Code 2.1.328, SW-008):

1. Write everything down: state, the task's next step, open questions. `record.sh flush <folder>`, then commit anything else.
2. Find your terminal: `orca terminal show --json` (`term_…`).
3. Start in the background, then end your turn at once with one line ("Resetting my context: everything is in my files."):

   ```bash
   sleep 25; MSYS_NO_PATHCONV=1 orca terminal send --terminal <your term_…> --text "/compact" --enter --wait-submit 20 --json
   ```

   - `MSYS_NO_PATHCONV=1` is needed in Git Bash: without it `/compact` becomes `C:/Program Files/Git/compact` (SI-015, seen with `/clear`).
   - The delay must outlast the end of your turn: a command typed while the turn runs arrives as a message, not as a command.
   - For `/clear`, Orca answers `input_accepted` with "no turn start was observed": a local command starts no model turn. That is expected, not a failure.
4. After the reset the session is idle: the next message (the user's, the super's) wakes it with its memory reloaded. A sub resets itself only when its task is reported and it has nothing running, so nothing waits on it.

Other agents:
- Codex has `/compact` and a `PreCompact` hook event in its program; `templates/codex-hooks.json` runs the same flush through `codex-hook.sh precompact`. Not yet seen to fire in a session: flush by hand before `/compact` until it is.
- Antigravity has `/compact` but no compact hook event (agy 1.5.12 lists PreInvocation, PostInvocation, PreToolUse, PostToolUse, SessionStart, Stop). Always run `record.sh flush <folder>` yourself before `/compact`; after an automatic compact, the reload block's Health names any record still queued. It has no `/clear` verified yet: end its session and start a new one in the same folder (`create-sub-orchestrator.md`, step 5).

## Giving a sub its next task

Verified (Orca 1.4.266, 2026-11-20, with a probe worker; SI-007, SI-010, SM-008, SM-013, SM-015):

- **The next task goes to the same terminal**, once the sub has reported `worker_done` for the previous one:

  ```
  orca orchestration worker-start --spec-file <spec file> --task-title "<task ID>" --terminal <the sub's term_…> --json
  ```

  Run it through `launch.sh` (step 1 of "When the usage limit stops everything"), with `--provider <the sub's agent>` when it is not Claude: with no `--agent`, that is how the start is checked against the right limit.

  The sub keeps its conversation (the probe recalled a word from the task before), its terminal stays retained, and the start gets a **new dispatch and Orca task ID**: record them in `state/sessions.md`. Omit `--agent`, `--model`, `--effort` and `--worktree`: it runs where the terminal is. The handle is the `terminal` of the sub's first start receipt. Before `autoReleaseAt` this also cancels an automatic release; a sub started with `--keep-open` has none.
- **Never `send` a new task or a piece of information to a finished sub.** `orchestration send` to a settled dispatch starts a follow-up Task in a **new session with no context** (`delivery: reopened`), even after `--keep-open` (seen in the alpha). No message type only informs a finished worker: put the information in its next specification.
- **Never give a task to a busy sub.** A `send` to a working sub reaches it as a message when its turn ends, not as a task (seen in the alpha). Wait for its `worker_done`, then start the task in its terminal.
- **A session waiting for an answer asks with `orca orchestration ask`** and ends its turn: the coordinator gets a `question`, no "Worker stopped without reporting" escalation is raised, and the reply wakes the session (verified). A sub that ends its turn while waiting for its own workers still raises that escalation. The super checks the sub's last report: if it said it waits for its workers, the super does nothing and ends its turn, without writing to the sub (a message re-arms the escalation; seen in the alpha, SM-013).
- **Its context:** each task adds to the sub's conversation. Past `limits.context.reset`, the sub resets itself at the end of its task (above) before the next one is given.
- **Its identity is its terminal**, which stays the same across tasks and `/clear`; the dispatch changes with every task. The sub writes both in its lock, and a lock with its own terminal is its own. A new session of the sub, in another terminal, checks the old lock as usual: a `followUpOf` predecessor whose dispatch is settled is gone, and the lock is replaced with no question.

**Chat workers.** Whether a worker runs as a chat or as a terminal follows the user's own Orca setting for new agent tabs; `worker-start` has no flag for it. A chat worker has no terminal, and the reuse and the self-reset above need one. At setup, ask the user to keep new agent tabs as terminals, and check the `terminal` field of each start receipt. With a chat sub, end its session at the end of each task and start a new one in its folder.

## When the usage limit stops everything

The usage limit stops every session of the agent at once. Claude Code says so ("limit reached", "continuing automatically at …"), and an Orca restart in the meantime can lose every terminal (SI-013).

1. **Before it: the usage check.** `limits.usage` in the super's `.orchestrator.json` sets the window, a budget of tokens read in it, and the workers' worktrees folder: `{ "window_hours": 5, "budget": <tokens>, "worktrees": "<folder>" }`. Nobody publishes the plan's limit in tokens: the user sets the budget from experience (in the alpha, the 5-hour limit of a Claude plan came at about 30M tokens read; SI-012), and `null` turns the check off. Every orchestrator, super or sub, starts its subs and workers through the check, never with a bare `worker-start`:

   ```bash
   bash <skill folder>/scripts/launch.sh <your folder> [--essential] [--no-resume] [--provider P] <worker-start arguments...>
   ```

   It finds the super's config, applies the steps below, and only then runs the start through `orca.sh` (exit 3 = refused, with the reason). Each provider has its own limit and its own reset, and a start is checked only against its own provider's, the `--agent` value: a Claude limit never blocks a Codex or Antigravity start, nor the other way round. A start with no `--agent` (the next task in an open sub's terminal) counts as Claude unless `--provider` names the sub's agent.
   - **Claude:** the budget (`tokens.sh --total` counts only Claude calls), and Claude's own 5-hour and weekly limits as the status line last saw them (`scripts/statusline.sh` writes them to `~/.claude/orchestrator-claude-limits`; a window whose reset has passed is skipped).
   - **Codex:** its own quota, `rate_limits.primary` in its newest rollout, with `resets_at`.
   - **Antigravity:** its own quota, from `agy -p /usage` (a slash command, no model call, about 5 s; from Git Bash it needs `MSYS_NO_PATHCONV=1`, or `/usage` is sent as a prompt). One line per model group and limit, with the share left and the reset: the group of `--model` (`gemini*` is "Gemini Models", any other "Claude and GPT models"; with no `--model`, the group with the least left). If it cannot be read, the start goes on with a note.
   - **Any other agent:** its quota is not readable here; the start goes on with a note, and a limit hit mid-work is handled as in step 2.

   A refused start prints `resume-at: <ISO time, UTC>` and queues itself for the automatic resume (below); `--no-resume` only prints the time. Starts are taken one at a time under a lock. Verified on the alpha's transcripts (2026-11-22): 42 % went on, 85 % was refused without `--essential`, 253 % was refused.
   - below 80 % of the limit (the budget, or the provider's own): go on;
   - from 80 %: start nothing new that is not needed to finish the open step (`--essential`); tell the user once, with the table (`tokens.sh` without `--total`);
   - from 95 %: every orchestrator writes down where it is and commits (the next session will resume from that), and no session is started until the window turns.
2. **When a session reports the limit** (at a start or mid-work): start nothing new on that provider (the others go on). A start refused by `launch.sh` has already queued itself. For a task stopped mid-work, save it and schedule its one wake in one call, from the orchestrator that owns the task (the session itself if it can still run a command, otherwise the orchestrator that sees the stop):

   ```bash
   bash <skill folder>/scripts/continuation.sh hit <your folder> --task <id> --dispatch <its dispatch> --terminal <its terminal> --agent <its agent> [--model <id>] [--worktree <selector>] --step "<step>" --done "<what is done>" --next "<what is next>"
   ```

   It writes the checkpoint to `state/continuation/<task>.tsv` in your folder (atomically, under a per-task lock) and takes the reset only from the agent's own source, through `scripts/quota.sh`: Claude's status-line `rate_limits` (`~/.claude/orchestrator-claude-limits`), Codex's `rate_limits.primary.resets_at` in its newest rollout, Antigravity's `/usage`. The wake is that reset plus 5 minutes, queued with `resume.sh` ("Resuming on its own"). When the source gives no reset (no limits file, no reset in the rollout, a limit not at 95 % in the reading), it records `resets_at: unknown: <why>` and schedules nothing: never a guessed time. That task is then woken by the next orchestrator start, whose reload lists it under "Usage limit", or by the user. Record the checkpoint and the wake in `reports/sessions-log.md` and tell the user when it resumes, and whether another agent could take the work meanwhile (`agent-support.md`). When the task is finished, `continuation.sh done <your folder> <task>` clears its checkpoint and its pending wake.
3. **After a crash or restart, resume:**
   - The super takes over its own lock if its conversation came back in a new terminal: the old terminal is not listed any more.
   - For each sub with an open task: read its lock, `state/tasks.md` and its resume notes, check that its dispatch is gone (`worker-show`), and relaunch it on its open task (`create-sub-orchestrator.md`, step 5) with a specification that says "resume task <id> from your files".
   - Each sub does the same with its workers: a lost worker's worktree is kept if its branch has work, and a new worker continues it; otherwise it is removed (`orca worktree rm --force --delete-branch`).
   - Record what was lost and relaunched as a decision.

### Resuming on its own (SB-005, the user's request)

When the limit stops a start or a session, the resume is scheduled by a script, so neither the user nor the super has to do it by hand (the user's request, 2026-11-23):

1. **A start refused by `launch.sh`** (at 80 % without `--essential` or from 95 %) prints `resume-at: <ISO time, UTC>` and queues its own command with `scripts/resume.sh --provider <its provider>`. The time is that limit's reset (Codex's `resets_at`, Antigravity's from `/usage`, Claude's from the status line); for the Claude token budget, the oldest call of the window (`tokens.sh --oldest`) plus `window_hours`; always plus 5 minutes.
2. **A task stopped mid-work** is saved and woken by `scripts/continuation.sh` ("When the usage limit stops everything", step 2). Its wake is one line in the same `resume.sh` queue, `bash <skill folder>/scripts/continuation.sh wake <your folder> <task>`, at the source's reset plus 5 minutes. The queue never holds a line twice, so a task has at most one wake whatever calls `hit` again. The wake, under the task's lock (a second wake that finds the lock held only says so and exits):
   - finds no checkpoint, or one already `resumed`: it only cleans up (its line and, when the queue is left empty, the automation);
   - Orca reports the dispatch's task completed or cancelled (`worker-show`, then `task-list --run`): it clears the checkpoint and the wake;
   - the limit is still at 95 % or more in its source: it rearms once, the same line at the new reset (under `--run`, through exit 3, as a refused `launch.sh` does);
   - the dispatch is live and its terminal is still listed (or it is a chat, with no terminal): it sends `Sigue` to that same session (`orchestration send --to dispatch:<id>`), with no second session;
   - the dispatch is live but its terminal is gone: it stops and asks for reconciliation, never guessing;
   - otherwise (exited or unknown): it starts one new session through `launch.sh` with the specification "Resume task <id> from your files and the checkpoint." plus the checkpoint (`state/continuation/<task>.resume-spec.md`), and records the new dispatch and terminal.

   A failed schedule is recorded in the checkpoint (`wake: failed: <why>`), `hit` exits 1, and the line stays queued: the next `resume.sh` call for that provider schedules it, and the reload lists it meanwhile. Without a known reset there is no wake: the next orchestrator start lists the task under "Usage limit", and the user, or that orchestrator once the limit has reset, runs `continuation.sh wake`.
3. **`resume.sh`** keeps one resume per workspace and provider, each at its own reset: for Claude the queue in `state/resume-queue.sh` and the automation's ID and time in `state/.resume-automation`; for another provider `state/resume-queue-<provider>.sh` and `state/.resume-automation-<provider>`. A later call adds its command to the queue and keeps the automation, unless it is gone or set later, then it is replaced by one at the earlier time. It prints `resume-at:` and `resume-automation: <id>`; record the ID in `state/sessions.md`. The automation is one Orca run:
   - a super bot (`"bot": "<name>"` in the super's `.orchestrator.json`): `--bot <name> --runs-in chat --once --by <time>`;
   - otherwise a new Claude session in the workspace: `--provider claude --workspace path:<workspace> --trigger "<min> <hour> <day> <month> *"` (`--once` is for bots only; with a cron trigger it created nothing, Orca 1.4.266). A cron with the day and the month runs once a year, so the run removes it first.
4. **The run** executes `resume.sh <workspace> --run <provider>`. It removes that provider's automation and replays the queue in order. It removes each successful command from the queue before starting the next. A quota refusal from `launch.sh` keeps the command at the head and schedules the next run. When replay finishes, resume the workspace as "After a crash or restart, resume" says and tell the user what was relaunched and what was refused again.

   Replay marks the head with `# resume-in-flight: ` before invoking it. After interruption or any other failure, replay stops at that entry. Once the replay process has stopped, inspect the Orca receipt when available, then remove the entry if the dispatch was accepted or strip the prefix if you confirmed it is safe to retry. Keep the entry marked while the outcome is uncertain. A legacy `resume-queue*.sh.running` file may contain commands already dispatched and needs the same reconciliation before replay. After reconciling, run `resume.sh <workspace> --run <provider>` again. If an interrupted process left a lock directory, remove it only after confirming the owner and its command have stopped.

   Verified (2026-11-23, Orca 1.4.272, CLI help): `worker-start --retry-request` requires an earlier request ID, and `worker-show` requires a Dispatch ID. The queue has neither when replay is interrupted before the receipt arrives.
5. **Sessions that survived** resume by themselves when the window turns (Claude Code continues the turn it was in): the resume only relaunches what is gone, and never starts a second session of a sub that is alive (`SKILL.md`, the lock check).
6. **Where the woken session finds what to run.** The automation's message is only `Sigue`. What to run is printed by the memory reload (`scripts/reload.sh`, section "Usage limit"): each provider's queued commands with their automation time and the `resume.sh --run` command, and every checkpoint in `state/continuation/`. Per agent:
   - **Claude** (a new super session from the cron automation): the SessionStart hook prints the reload at startup. Implemented, tested by fixture; not verified live.
   - **Claude bot** (the super bot's chat, `--once --by`): the message arrives in the bot's running conversation, which got the reload at its own start; when the bot has run since, it reruns `reload.sh <workspace>` by hand on `Sigue` (`super-bot.md`). Implemented, tested by fixture; not verified live.
   - **Codex**: `reload.sh` runs through `scripts/codex-hook.sh` at its session start (unchanged, so its hooks need no new trust). Implemented, tested by fixture; not verified live.
   - **Antigravity**: the PreInvocation hook prints the reload in compact mode at every user turn, the "Usage limit" section included. Implemented, tested by fixture; not verified live.

Verified (2026-11-23, Orca 1.4.266): `resume.sh` created a bot automation with `--once --by`, kept it for a later time, replaced it for an earlier one, and `--run` removed it and reran the queue. Per provider (2026-11-23, Orca stubbed): separate queues and automations for claude, codex and antigravity, each kept, replaced and run on its own; `launch.sh` refused an Antigravity start on the real `/usage` (Gemini weekly at 0 % left) and let Claude, Codex and Cursor starts through. To verify: that the automation fires at the minute and the bot's chat runs the resume as written. Mid-task continuation (2026-11-24) is **tested by fixture only** (`tests/quota-continuation.sh`, stubbed Orca, fake limits and rollouts): the checkpoint, the reset from each source, the unknown reset, overlapping wakes, an expired terminal, a rearm, a completed task and a failed schedule. Not verified live: that `send --to dispatch:<id>` wakes a session stopped on its limit, and the exact `worker-show` liveness of such a session.

**Gaps, documented instead of guessed:** Claude's limits are only as fresh as the last status-line refresh of an orchestrator session, and only the token budget is checked when none has run; a Codex quota is read only from a rollout of the last 5 hours; `tokens.sh` counts an Antigravity conversation only when `history.jsonl` ties its ID to a folder; agents other than these three are not checked before start.
