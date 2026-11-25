# When something fails in Orca

Read this when a start, a session or Orca itself fails (`references/orca-commands.md`).

- If `worker-start` fails, do not run it again: read `failedStage` in its answer and follow `references/recovery-and-cleanup.md` of the Orca guide (`orca skills get orchestration`).
- **A lost `orca agent launch` reply (an independent sub).** The launch result carries an `operationId`. `launch.sh --independent` prints it with the exact command `MSYS_NO_PATHCONV=1 orca agent launch ... --retry-launch <operationId>`: run that command from the same directory and host, never a fresh launch, which would start a second session. If no receipt came back, the start may have happened: check `orca agent list --worktree <sel>` first. A resume replay that may have started goes to `<P>.reconcile` with that command. The session ID is not in the launch result: it shows in `orca agent list` once the agent first reports, matched by its `paneKey` (`session.sh pane <paneKey> <worktree>`); `pending` is normal for a moment.
- **The task prompt was not delivered** (`worker-start` answers `ok` with `state: outcome_unknown` or the warning `turn_start_unobserved`): the agent may have started with an empty prompt. Read the session (`orca orchestration worker-read --dispatch "{id}"`, or `orca terminal read`). If it is working, do nothing. If its prompt is empty, tell the user and, with their OK, stop it and retry it (next point). Never retry while it may be alive: there would be two.
- **An unknown model is retried once by `launch.sh` itself.** If Orca rejects the model before the agent starts, `launch.sh` starts the worker again with the agent's default model and warns on stderr which `tiers.<agent>.<tier>.model` to fix. Fix that tier afterwards; do not repeat the start yourself.
- **To retry a start by hand** (any other failure): stop the failed one first (`bash "{skill folder}/scripts/orca.sh" "{your folder}" orchestration worker-stop --dispatch "{id}"`), then
  ```
  bash "{skill folder}/scripts/launch.sh" "{your folder}" --task "{Orca task id}" --retry-of "{dispatch id}" --worktree "{the same selector}" [--keep-open] --agent "{agent}" --model "{id}" [--effort "{level}"]
  ```
  `--retry-of` needs `--task` (the `task_…` of the failed start, not `--spec-file`) and inherits nothing: repeat the worktree, the agent, the model (leave it out if the tier has none) and `--keep-open`. That is why the Orca task ID of every start is recorded in `state/sessions.md`. The retry gets a new dispatch ID: update the lock and the sessions files.
- **A session stopped on an error** (`stopReason: errored`, for example a network error): part of its turn may already have happened. Read what it did (`worker-read`), check the facts yourself (receipts, worktrees, commits, files), and then send it a message saying what is already done and to check before acting again. Never ask it to repeat the turn blindly.
- An `escalation` with `stopReason` means a session stopped without finishing: steer it with `send`, stop and retry it, or tell the user. From a sub whose last report said it waits for its workers, it is expected: do nothing and do not write to it (`references/context.md`).
- A session that is silent is not proof that it ended: check it (`worker-show`, `terminal list`) before treating it as gone.
- Never mark a reported failure as completed.
- If Orca itself does not answer, stop launching sessions, tell the user, and record it as a known issue. Your files keep everything, so nothing is lost when Orca comes back.
