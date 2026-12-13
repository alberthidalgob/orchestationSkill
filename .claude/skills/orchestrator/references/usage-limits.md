Read this when a usage limit hits, a start is refused, a resume is queued, or a checkpoint is paused.

## When the usage limit stops everything

A usage limit can stop every session of the agent at once. Claude Code prints "limit reached" or "continuing automatically at …". An Orca restart in the meantime can lose the terminals.

1. **Before it, use the launch check.** Start every sub and worker through `launch.sh`. The super's `.orchestrator.json` sets `limits.usage` to `{ "window_hours": 5, "budget": <Claude tokens read>, "worktrees": "<folder>" }`. The user chooses the budget from experience. Use `null` for `budget` to disable the token budget check.

   ```bash
   bash "{skill folder}/scripts/launch.sh" "{your folder}" [--essential] [--no-resume] [--provider "{provider}"] "{worker-start arguments...}"
   bash "{skill folder}/scripts/launch.sh" "{your folder}" --independent [--essential] [--no-resume] --agent "{agent}" --worktree "path:{sub folder}" --spec-file "{file}"
   ```

   An independent start accepts `--agent`, `--worktree`, `--spec-file` or `--prompt`, `--model` and `--effort`. An unsupported flag exits 2. Without `--agent`, the check uses Claude unless you name the sub's provider with `--provider`.

   Each provider has its own gate. Claude's token budget and the provider's short quota allow ordinary starts below 80%. At 80%, use `--essential` only for starts needed to finish the open step. Tell the user once, with the `tokens.sh` table. A long quota window can print a note below 95%. At 95% in any applicable window, all starts on that provider are refused. Write down where you are and commit so work can resume. The other providers can still launch.

   Claude's quota comes from the status-line file. Codex's comes only from its newest rollout in the last 5 hours, so it is `unknown` before the first run of the day when there is no recent rollout. Antigravity has no quota source. `unknown` means the quota is unmeasured. Launch and watch the first answer for a limit message. Handle a stop mid-work as below. For exit 3, see [Resuming on its own](#resuming-on-its-own).

   Claude Code refreshes `orchestrator-claude-limits` when it runs the skill's status line with rate-limit data. Orca chat view leaves this file untouched.

2. **When a session reports the limit**, stop new starts on that provider. A start refused by `launch.sh` reports whether it was queued. For a task stopped mid-work, the orchestrator that sees the stop writes the checkpoint in its own folder (the owner folder below) and requests one wake: the super for a sub it dispatched, a sub for its workers, and a sub for its own task when it runs as an independent session. A stopped worker writes nothing; it reports the stop and its orchestrator runs `hit`.

   ```bash
   bash "{skill folder}/scripts/continuation.sh" hit "{owner folder}" --task "{id}" --dispatch "{its dispatch}" --terminal "{its terminal}" --agent "{its agent}" [--model "{id}"] [--worktree "{selector}"] --step "{step}" --done "{what is done}" --next "{what is next}" -- "{the original worker-start arguments}"
   ```

   For an independent sub, replace `--dispatch` and `--terminal` with `--session "{orca_session_id}"` and pass the original independent launch arguments after `--`, omitting `--independent`. You may add its `--terminal` and `--pane`: a wake that misses the session ID in the list mails that terminal while it is live, and launches anew only after a confirmed exit or two complete inventories without it. Record the checkpoint and wake in `reports/sessions-log.md`, commit, and tell the user when it resumes and whether another agent can take the work meanwhile. See `agent-support.md`.

   Read `checkpoint:`, `resets-at:` and `wake:`. The script uses the provider's reported reset or handles the missing reset itself. If `wake:` reports `unknown` or `failed`, use the manual wake below. A second hit of the same dispatch reuses its checkpoint, even under another task name; older duplicates are marked superseded and their wakes dropped. A start that never reached Orca leaves the checkpoint paused and counts it in `prestart_failures`. A transient failure (a quota refusal, a lock that timed out, a temporary file) rearms the wake, at most twice. A permanent one (bad arguments, a resume spec that cannot be prepared, `launch.sh` exit 2), or the third transient one, exits 1 without a new wake, so a queued replay counts it and moves the line to `<provider>.dead` after three failures. Without `-- <argv>`, `hit --dispatch` takes the start arguments from `state/launches/<dispatch>.argv`. An unknown reset can still have a scheduled wake, so check the `wake:` line. When the task finishes, run `continuation.sh done "<owner folder>" "<task>"` to clear its checkpoint and pending wake.

3. **After a crash or restart, resume:**
   - The super takes over its lock if its conversation came back in a new terminal and the old terminal is no longer listed.
   - For a task with a checkpoint, use its wake below.
   - For a sub with another open task, read its lock, `state/tasks.md` and resume notes. Verify its session is gone as described in `session-lock.md`, then relaunch it on the open task (`create-sub-orchestrator.md`, step 5) with a specification that says "resume task <id> from your files".
   - A sub does the same for its workers. Keep a lost worker's worktree if its branch has work and start a new worker to continue it. Otherwise remove it with `orca.sh "{your folder}" worktree rm --worktree "<selector>" --force --delete-branch`.
   - Record what was lost and relaunched as a decision.

### Resuming on its own

**A refused start.** Exit 3 and `resume-at: <ISO time, UTC>` mean the start is queued. Record the `resume-automation: <id>` in `state/sessions.md` when printed. The time is based on the refusing windows, with backoff if an exhausted window gives no reset. If you see `reset-at: <ISO time> (not queued)`, scheduling failed or you used `--no-resume`. Start again after that time. A scheduling failure from `resume.sh` or `continuation.sh hit` exits 1.

**A start launched by hand.** `resume.sh "<owner folder>" [--provider P] --drop --task "<id>" | --task-title "<title>"` drops every queued start of that task. Without `--provider` it cleans the claude, codex and antigravity queues. `launch.sh` calls it after Orca accepts a start. The replay skips a queued start only when Orca reports a live, active dispatch of the same task in the same `--terminal` or `--worktree`; a live dispatch whose task is completed, or one it cannot prove is the same start, sends the line to `<provider>.reconcile`.

**A queued resume.** The automation prompt tells the session to run only this command and end its turn. An automation session skips the folder's session lock, including when it names a live owner. `--run` moves the automation to a near retry 5 minutes on and removes it only once the queue is empty. The prompt says to run it in the background or with a 10-minute timeout and wait for it. A second run that finds one in progress prints `resume: a run is in progress` and exits 0. A run that cannot take the queue lock in time prints `resume: lock timeout on <queue>, nothing replayed` on stderr, exits 1 and changes nothing.

```bash
bash "{skill folder}/scripts/resume.sh" "{owner folder}" --run "{provider}"
```

The memory reload's "Usage limit" section shows the command, the automation time and any open checkpoints. If the section is stale or missing when a bot receives the prompt, run `reload.sh "<owner folder>"` first. See `super-bot.md`. A live session may continue when its window turns. Use its checkpoint wake if one exists.

**Read the run result.** It prints `run: N done, N kept, N dead, N reconcile` when replay reaches its summary. Exit 0 means the queue was processed. Exit 3 means quota still refused a command and another run was scheduled. Exit 1 means work remains or the run failed. Read any error and each `attention: <file>` line.

- A `.dead` file lists commands that will not run again. Read why, fix the cause and queue the command by hand if still needed.
- A `.reconcile` file lists starts that may have happened. Check Orca (`worker-list`, `terminal list`) and the worktree. To recover an independent launch receipt, run the supplied retry command from its original directory and host. Start by hand only after confirming the original start did not happen. Delete the line once resolved, then run `resume.sh "<owner folder>" --run "<provider>"` again.
- If replay asks you to reconcile an interrupted legacy batch, check the reported file the same way before replay. Remove a leftover lock directory only after confirming its owner and command have stopped.
- On `queue empty:`, follow "After a crash or restart, resume" above. Tell the user what relaunched, what was refused again and what needs attention.

**A paused checkpoint.** Use the wake queued by `hit`. If there was no scheduled wake, check "Usage limit" in the reload and run this after the quota resets:

```bash
bash "{skill folder}/scripts/continuation.sh" wake "{owner folder}" "{task}"
```

The wake uses the existing session when it can verify it is still present and can launch one replacement when Orca confirms it is gone. If the wake asks for reconciliation, check Orca and the worktree before retrying. If another wake holds the task lock, let it finish. A still-exhausted limit can schedule another wake. When the reset time is unknown, the wake starts nothing and defers itself by an hour.

If you receive `Continue where you left off. Next: <next>.`, do that step. If you receive "Resume task <id> from your files and the checkpoint", read the checkpoint (`state/continuation/<task>.tsv`), your notes and the branch, then continue from `next`. Use `continuation.sh show "<owner folder>"` to list open checkpoints.

**A worker stopped without a checkpoint.** Run `continuation.sh scan "<owner folder>"`: reload prints the scan command when a launch record exists, and reload makes no Orca call. The scan covers dispatched Claude, Codex and Antigravity workers. It names the task from the launch record's `--task` or `--task-title`, then the worker name. For an independent sub use `hit --session`. A `scan: <dispatch> ended without a checkpoint` line means you should check the worker and worktree before deciding how to recover it. A scan exit 1 means a checkpoint could not be saved or scheduled. Check its output.

**Verification.** Orca 1.4.266 was used to create, keep, replace and remove a bot resume automation and replay its queue. Separate providers and mid-task continuation are tested by fixture (`tests/quota-continuation.sh`). The automation firing into the bot's chat and an Orca wake into a live session stopped on its limit remain unverified live.
