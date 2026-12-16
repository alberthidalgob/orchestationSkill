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
   - **Bookkeeping in one call.** During a task, queue records with `record.sh --queue` (task, session, decision, debug). A queued decision prints its D-NNN immediately. At the task's end, run `record.sh flush "<folder>"` to commit them together. Use `record.sh "<command>"` directly when someone needs the record now. See `reports.md`, "Records".
   - **Read in one call.** When a step needs several files, read them all in one call (`cat a b c`, or one `sed -n` per file in one command), not one call each.
   - **Large tool output.** Ask a connector or tool for large output in smaller pages (a limit, offset or filter), not as one huge result.
   - **Long output** (idea from Headroom). Pipe new build, test or diff output through `scripts/squeeze.sh` (`<command> 2>&1 | bash "<skill folder>/scripts/squeeze.sh" [--diff]; echo "exit: ${PIPESTATUS[0]}"`). Read the full output from the printed path if you need more. Never squeeze search output or change output already in the context. A specification gives paths and excerpts.
4. **Measure.** `scripts/tokens.sh "<workspace>" [--hours N] [--also "<worktrees folder>"]` reports calls, context size, tokens read, cache share and output per session for the last N hours (default 5). Pass the workers' worktree root with `--also`. The super runs it at each task's end and on request and adds the snapshot and what drove the cost to `reports/token-usage.md`. A low cache share can mean the start of the context keeps changing.

## Resetting yourself

**Automatic, in Claude Code.** The skill's settings (`templates/claude-settings.json`, `templates/bot-claude-settings.json`) set `"autoCompactWindow": 160000` for terminals and bot chats. Memory reloads after each automatic compact. The setting has a minimum of 100000 and can lower larger windows. Automatic compaction was verified on Claude Code 2.1.330.

**At each task's end: flush, then compact.** This is the rule, not an option. Measured: two subs ran at 80–126k for a whole working day, about 110 calls each, because nobody compacted between tasks; every call re-reads the whole context, so the bill is calls × context. A fresh session costs ~50k to reload, so the user chose `/compact` at each task's end over a reset by size.
1. Close the task: report it, then `record.sh flush "<folder>"` (one call, one commit; it names any record it could not write).
2. If you are a sub, run `cleanup.sh "<folder>"` and then `cleanup.sh "<folder>" --apply` to release settled workers, clear a verified dead lock and remove eligible worktrees. Show the user the approval list (`roles/sub.md`, step 5).
3. `/compact`, scheduled as in "How to type it" below. Claude Code also flushes queued records before auto-compaction.
4. After the compact, the reload block gives your state. Read everything the next step needs in **one** call, not file by file.

**Other agents:**
- Antigravity (agy 1.5.12) also compacts automatically and has `/compact`. The format of `AGY_CLI_AUTO_COMPACT_OVERRIDE` still needs verification.
- Codex: `model_auto_compact_token_limit = 160000` in the folder's `.codex/config.toml` (`templates/codex-config.toml`); it also has `/compact`. Found in the program, to verify in a session.

Memory is in files, so a reset loses nothing that was written down. In Claude Code, `/clear` empties the conversation and `/compact` replaces it with a summary; both run the `SessionStart` hook, which prints the memory back (`memory.md`).

- **`/compact`** at each task's end (above), and in the middle of a task past `hard`: the summary keeps the thread of the conversation.
- **`/clear`** only when the user asks for it or the summary itself has gone wrong: it reloads from the files alone (~50k).

**How to type it.** Only the session itself can type into its own pane, and only while it is idle (Orca: "never type into another agent's input"). So the session schedules the command and ends its turn:

1. Write everything down: state, the task's next step, open questions. `record.sh flush "<folder>"`, then commit anything else.
2. Find your terminal: `orca.sh "{your folder}" terminal show` (`term_…`).
3. Start in the background, then end your turn at once with one line ("Resetting my context: everything is in my files."):

   ```bash
   bash "{skill folder}/scripts/orca.sh" "{your folder}" terminal wait --terminal "<your term_…>" --for tui-idle --timeout-ms 600000 && bash "{skill folder}/scripts/orca.sh" "{your folder}" terminal send --terminal "<your term_…>" --text "/compact" --enter --wait-submit 20
   ```

   - Wait for `tui-idle` before sending. A command sent mid-turn arrives as a message. If the wait times out, leave the input alone.
   - For `/clear`, Orca answers `input_accepted` with "no turn start was observed": a local command starts no model turn. That is expected, not a failure.
4. After the reset the session is idle: the next message (the user's, the super's) wakes it with its memory reloaded. A sub resets itself only when its task is reported and it has nothing running, so nothing waits on it.

Other agents:
- Codex's `PreCompact` hook is still unverified in a session. Flush by hand before `/compact`.
- For Antigravity, run `record.sh flush "<folder>"` before `/compact`. After automatic compaction, the reload block's Health names any queued records. For a fresh context, end the session and start a new one in the same folder (`create-sub-orchestrator.md`, step 5).

## Giving a sub its next task

Facts about Orca:
- **An independent sub (no Dispatch) gets its next task by mail to its session:** `bash "{skill folder}/scripts/orca.sh" "{your folder}" orchestration send --to "orca_session_id:{id}" --type dispatch --subject "[{task ID}] {title}" --body-file "{spec file}"`, once it has reported the previous one (`communication.md`, "Messages to subs"). It keeps its conversation. If Orca returns `session_caller_terminal_agent`, send to the same pane's terminal handle. Check whether it is still listed with `session.sh alive "<id>"`. A listed session in state `done` is idle.
- **The next task goes to the same terminal**, once the sub has reported `worker_done` for the previous one:

  ```
  bash "{skill folder}/scripts/launch.sh" "{your folder}" --spec-file "{spec file}" --task-title "{task ID}" --terminal "{the sub's term_…}"
  ```

  Run it through `launch.sh` (step 1 of ["When the usage limit stops everything"](usage-limits.md#when-the-usage-limit-stops-everything)), with `--provider "<the sub's agent>"` when it is not Claude: with no `--agent`, that is how the start is checked against the right limit.

  The sub keeps its conversation (the probe recalled a word from the task before), its terminal stays retained, and the start gets a **new dispatch and Orca task ID**: record them in `state/sessions.md`. Omit `--agent`, `--model`, `--effort` and `--worktree`: it runs where the terminal is. The handle is the `terminal` of the sub's first start receipt. Before `autoReleaseAt` this also cancels an automatic release; a sub started with `--keep-open` has none.
- See communication.md, Messages to subs.
- **A session waiting for an answer asks with `orca orchestration ask`** and ends its turn: the coordinator gets a `question`, no "Worker stopped without reporting" escalation is raised, and the reply wakes the session (verified). A sub that ends its turn while waiting for its own workers still raises that escalation. The super checks the sub's last report: if it said it waits for its workers, the super does nothing and ends its turn, without writing to the sub (a message re-arms the escalation).
- **Its context:** each task adds to the sub's conversation. Past `limits.context.reset`, the sub resets itself at the end of its task (above) before the next one is given.
- **An independent sub's identity is its session ID** (`orca_session_id:<id>`, lock kind `agent session`), which stays the same across tasks and `/clear`; there is no per-task dispatch to record. **An older sub's identity is its terminal**, which stays the same across tasks and `/clear`; the dispatch changes with every task. The sub writes both in its lock, and a lock with its own terminal is its own. A new session of the sub, in another terminal, checks the old lock as usual: a `followUpOf` predecessor whose dispatch is settled is gone, and the lock is replaced with no question.

**Chat workers.** Whether a worker runs as a chat or as a terminal follows the user's own Orca setting for new agent tabs; `worker-start` has no flag for it. A chat worker has no terminal, and the reuse and the self-reset above need one. At setup, ask the user to keep new agent tabs as terminals, and check the `terminal` field of each start receipt. With a chat sub, end its session at the end of each task and start a new one in its folder. An independent sub is started with `orca agent launch --surface terminal`, so it is always a terminal.

For the launch check, usage-limit interruptions and recovery, see
[Usage limits](usage-limits.md).
