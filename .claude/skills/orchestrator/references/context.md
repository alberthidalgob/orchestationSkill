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
   - **Subs:** at the end of each task, the sub resets itself (below) before its next task arrives.
   - **The super:** it resets itself at each task boundary and whenever the context passes the threshold.
2. **Thresholds** (`limits.context` in `.orchestrator.json`; defaults below). The status line shows each session's context, yellow from `reset` and red from `hard` (`scripts/statusline.sh`).
   - Past `reset` (default 120000): reset at the next boundary (the end of a task, a step of the cycle, or an answer to the user).
   - Past `hard` (default 160000): reset now. Write down where you are first.
   - A worker past `hard` is not left running: its sub stops it at its next report, records where it got to, and starts a new worker on the rest. If one task needs more, split it (`sdd-cycle.md`).
3. **Keep the context from growing:**
   - Never read bulk yourself (pages, logs, transcripts, long Orca answers): a `light` reader does, and gives back extracts (`SKILL.md`, "Read cheap, understand strong").
   - Filter Orca's answers to the fields you need (`| grep -o '"state":"[^"]*"'`) instead of reading the whole JSON.
   - Load `SKILL.md` and only the reference the current step needs; the reload block already gives your state.
   - Do the bookkeeping of one event in one call: the decision, its index line, the debug line and the commit together, not one call each.
4. **Measure.** `scripts/tokens.sh <workspace> [--hours N] [--also <worktrees folder>]` prints one row per session (calls, context now and at most, tokens read, output) for the last N hours (default 5, the usage window). The super runs it at the end of each task and when the user asks, and adds it to `reports/token-usage.md` as a snapshot with what drove the cost. Antigravity and Codex sessions are not counted yet.

## Resetting yourself

Memory is in files, so a reset loses nothing that was written down. In Claude Code, `/clear` empties the conversation and `/compact` replaces it with a summary; both run the `SessionStart` hook, which prints the memory back (`memory.md`).

- **`/clear`** at a task boundary: the task is closed and recorded, nothing of the conversation is needed. The session goes back to ~50k.
- **`/compact`** in the middle of a task, past `hard`: the summary keeps the thread of the conversation.

Only the session itself can type into its own pane, and only while it is idle (Orca: "never type into another agent's input"). So the session schedules the command and ends its turn (verified 2026-11-19, Claude Code 2.1.328, SW-008):

1. Write everything down: state, the task's next step, open questions. Commit.
2. Find your terminal: `orca terminal show --json` (`term_…`).
3. Start in the background, then end your turn at once with one line ("Resetting my context: everything is in my files."):

   ```bash
   sleep 25; MSYS_NO_PATHCONV=1 orca terminal send --terminal <your term_…> --text "/clear" --enter --wait-submit 20 --json
   ```

   - `MSYS_NO_PATHCONV=1` is needed in Git Bash: without it `/clear` becomes `C:/Program Files/Git/clear` (SI-015).
   - The delay must outlast the end of your turn: a command typed while the turn runs arrives as a message, not as a command.
   - Orca answers `input_accepted` with "no turn start was observed": a local command starts no model turn. That is expected, not a failure.
4. After the reset the session is idle: the next message (the user's, the super's) wakes it with its memory reloaded. A sub resets itself only when its task is reported and it has nothing running, so nothing waits on it.

Other agents: Antigravity has no `/clear` verified yet. End its session and start a new one in the same folder (`create-sub-orchestrator.md`, step 5).

## A sub comes back as a new dispatch

After a sub reports `worker_done`, Orca settles its dispatch; the next `orchestration send` answers `delivery: reopened` and starts a **new session** with a new dispatch, Orca task and terminal, even if the sub was started with `--keep-open` (seen in the alpha, SI-007, SI-010). This is a fresh session, which rule 1 wants anyway. So:

- A sub's identity is its **folder**; a dispatch is one of its sessions.
- Record each new dispatch and Orca task ID from the `send` receipt in `state/sessions.md`.
- The sub's lock check treats a predecessor dispatch of the same sub as gone: `worker-show` of the new dispatch gives `followUpOf: <old dispatch>`. Replace the lock, with no question to the user.

## When the usage limit stops everything

The usage limit stops every session of the agent at once. Claude Code says so ("limit reached", "continuing automatically at …"), and an Orca restart in the meantime can lose every terminal (SI-013).

1. **Before it:** when `tokens.sh` shows the sessions of the last 5 hours growing fast, tell the user before starting more subs or workers, with the table. Do not start sessions the user did not expect.
2. **When a session reports the limit:** start nothing new; record it in `reports/sessions-log.md`; tell the user, with the time it resumes, and whether another agent could take the work meanwhile (`agent-support.md`).
3. **After a crash or restart, resume:**
   - The super takes over its own lock if its conversation came back in a new terminal: the old terminal is not listed any more.
   - For each sub with an open task: read its lock, `state/tasks.md` and its resume notes, check that its dispatch is gone (`worker-show`), and relaunch it on its open task (`create-sub-orchestrator.md`, step 5) with a specification that says "resume task <id> from your files".
   - Each sub does the same with its workers: a lost worker's worktree is kept if its branch has work, and a new worker continues it; otherwise it is removed (`orca worktree rm --force --delete-branch`).
   - Record what was lost and relaunched as a decision.
