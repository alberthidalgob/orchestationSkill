# The session lock

One active session per folder (`references/orchestrator-model.md`). This is how you check it.

The active session is recorded in `state/lock.md`, with its identity, its kind and the time. Before acting, check it. Its format, one line each: `- Identity: <term_… | dispatch ID | orca_session_id:…>`, `- Kind: <terminal | dispatch | bot chat | agent session> (<role and how it was opened>)`, `- Since: <time from record.sh now>`, and on a takeover `- Previous: <identity> (<why it is gone>)`.

**Your identity** depends on how your session was opened:
- **A sub started independently** (`launch.sh --independent`, `orca agent launch`): its **session ID**, `orca_session_id:<id>` (from `session-id:` in the launch output, or `orca.sh "{your folder}" agent list`), kind `agent session`. It has no Dispatch, so there is nothing to update per task. Alive if `bash "{skill folder}/scripts/session.sh" alive "{id}"` exits 0 (listed); exit 1 is gone; exit 2 is unverifiable, so ask the user. A listed session whose state is `done` is open, only idle.
- **An older sub**, launched by the super with `worker-start`: its **terminal handle** (`orca.sh "{your folder}" terminal show`), which stays the same when the super gives it its next task in that terminal, and its current **dispatch ID**, from the preamble Orca gives it, which changes with every task. Write both; a lock with your terminal is yours, and you update its dispatch (`references/context.md`). A sub running as a chat has no terminal: its identity is its dispatch ID. Whether a dispatch is still alive: `orca.sh "{your folder}" orchestration worker-show --dispatch "{id}"`. This works whether the session is a chat or a terminal.
- **The super as an Orca bot:** its **session ID** (`orca_session_id:…`), kind `bot chat`; alive if `orca.sh "{your folder}" agent show "{id}"` finds it (`references/super-bot.md`).
- **The super**, opened by the user: its **terminal handle**. `orca.sh "{your folder}" terminal show`, without `--terminal`, returns the current session's terminal (`term_…`). Whether a terminal is still alive: `orca.sh "{your folder}" terminal list`. The workspace setup opens the super as a terminal for this reason. If the super was opened as a chat and has no terminal, it cannot prove who holds the lock: it asks the user.

**The check:**
- **No lock:** write yours and carry on.
- **A lock with your identity:** it is yours, from before a compaction. Carry on.
- **A lock with another identity:** check whether that session is alive, as above.
  - Alive: do nothing in this folder; tell the user that another session is the active one, and which. One exception: a session opened by the usage-limit resume automation runs only `bash "<skill folder>/scripts/resume.sh" "<folder>" --run "<provider>"`, even then (the replay holds its own lock). It does not take this folder's lock and does nothing else (`references/usage-limits.md`, "Resuming on its own").
  - Gone (its dispatch is settled or closed, its terminal is not listed, or `session.sh alive` finds its session ID absent from a complete `agent list`): replace the lock with yours, tell the user, and record the decision.
  - A predecessor of yours: a sub reopened by a `send` is a new dispatch whose `worker-show` gives `followUpOf: <the dispatch in the lock>` (`references/context.md`). Replace the lock with no question and no decision; note the new dispatch in `state/sessions.md`.
  - Orca does not answer, or the identity cannot be checked: ask the user whether to take over.

If you are a sub and a lock stops you, send the question to the super with `pile.sh add "<your folder>" "<task ID>" question waiting`, even before taking the lock. A question in your terminal alone will not reach the super.

**A sub also checks Orca,** because two dispatches can end up in the same folder. Run `bash "{skill folder}/scripts/orca.sh" "{your folder}" agent list --worktree "path:{your folder}"` (not `orchestration worker-list`: without `--run` that sees only the Run your own terminal is bound to, so it misses a second dispatch in the super's Run) and look for agents in the folder that are not you (and not your own predecessor in this terminal); `--state working` narrows it. A finished worker stays listed as `done`: that is not a live one. Your own session, or an independent sub of this folder, listed as `done` is open and idle, not closed. If another is working there: do nothing in the folder and tell the super, with both session IDs.

Remove your lock when your session closes cleanly. `revive.sh` and `launch.sh --independent --replace-dead` check for a live owner before removing the dead sub's lock. The full reload of the `SessionStart` hook shows the lock first (a bot's summary does not: read `state/lock.md` yourself); the check itself is yours (`AGENTS.md` asks for it before anything else).
