# The session lock

One active session per folder (`SKILL.md`, "An orchestrator is a folder and a session"). This is how you check it.

The active session is recorded in `state/lock.md`, with its identity, its kind and the time. Before acting, check it. Its format, one line each: `- Identity: <term_… | dispatch ID | orca_session_id:…>`, `- Kind: <terminal | dispatch | bot chat> (<role and how it was opened>)`, `- Since: <time from record.sh now>`, and on a takeover `- Previous: <identity> (<why it is gone>)`.

**Your identity** depends on how your session was opened:
- **A sub**, launched by the super with `worker-start`: its **terminal handle** (`orca terminal show --json`), which stays the same when the super gives it its next task in that terminal, and its current **dispatch ID**, from the preamble Orca gives it, which changes with every task. Write both; a lock with your terminal is yours, and you update its dispatch (`references/context.md`). A sub running as a chat has no terminal: its identity is its dispatch ID. Whether a dispatch is still alive: `orca orchestration worker-show --dispatch "{id}" --json`. This works whether the session is a chat or a terminal.
- **The super as an Orca bot:** its **session ID** (`orca_session_id:…`), kind `bot chat`; alive if `orca agent show "{id}" --json` finds it (`references/super-bot.md`).
- **The super**, opened by the user: its **terminal handle**. `orca terminal show --json`, without `--terminal`, returns the current session's terminal (`term_…`). Whether a terminal is still alive: `orca terminal list --json`. The workspace setup opens the super as a terminal for this reason. If the super was opened as a chat and has no terminal, it cannot prove who holds the lock: it asks the user.

**The check:**
- **No lock:** write yours and carry on.
- **A lock with your identity:** it is yours, from before a compaction. Carry on.
- **A lock with another identity:** check whether that session is alive, as above.
  - Alive: do nothing in this folder; tell the user that another session is the active one, and which.
  - Gone (its dispatch is settled or closed, or its terminal is not listed): replace the lock with yours, tell the user, and record the decision.
  - A predecessor of yours: a sub reopened by a `send` is a new dispatch whose `worker-show` gives `followUpOf: <the dispatch in the lock>` (`references/context.md`). Replace the lock with no question and no decision; note the new dispatch in `state/sessions.md`.
  - Orca does not answer, or the identity cannot be checked: ask the user whether to take over.

**A sub also checks Orca,** because two dispatches can end up in the same folder (seen in the alpha: two `worker_done` for one sub, SI-019). Run `orca orchestration worker-list --json` and look for rows whose `workspace` ends with your folder and whose `liveness` is `live`. A gone session can stay listed as `unverifiable` (with `state: abandoned`): that is not a live one (seen by the super bot, SB-001). Another one besides you (and not your `followUpOf` predecessor): do nothing in the folder and tell the super, with both dispatch IDs.

Remove your lock when your session closes cleanly. The super checks a sub's lock the same way before relaunching it, so it never starts two sessions of the same sub. The reload block of the `SessionStart` hook shows the lock first; the check itself is yours (`AGENTS.md` asks for it before anything else).
