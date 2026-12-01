# The tree, the folder and the session

## Tree (two levels)

```
user
└── super-orchestrator          the workspace folder, with .orchestrator.json (level: super)
    ├── sub-orchestrator G       subs\G\ inside the workspace, with .orchestrator.json (level: sub)
    │   └── worker sessions of G (there can be several per project)
    └── sub-orchestrator H       subs\H\
        └── worker sessions of H
```

| Role | Can write in | Talks to | Can create |
|------|--------------|----------|------------|
| Super-orchestrator | Its workspace folder, except `subs\`. In a sub's folder, only the initial skeleton. | The user and its subs | Sub-orchestrators (with the user's OK) |
| Sub-orchestrator | Only its folder in `subs\` | Its super and its worker sessions; the user, if the user writes in its session (see below) | Worker sessions for its project |
| Worker session | Only its repo or worktree | Only its sub-orchestrator | Nothing |

Once a sub exists, its folder belongs to it. The super can read it but does not edit it. Where each file lives: `references/workspace-setup.md`.

## An orchestrator is a folder and a session

- **The folder persists.** It holds everything the orchestrator knows and has decided: its config, state, reports and memory.
- **The config is `.orchestrator.json`.** Change one key in place (an edit of that line); never rewrite the whole file with a script that reformats it: the scripts read it with awk and grep, and a reformat changes what they see and makes the diff unreadable.
- **The session is temporary.** It can end, crash, be compacted or be closed, and that loses nothing: a new session started in the same folder reloads the folder and carries on (`references/memory.md`).
- **Closing a sub** closes its session, not its folder. The folder stays, with its project map and lessons, ready for the next session. Deleting a sub's folder throws that knowledge away: it is a destructive action and needs the user's OK.
- **One active session per folder.** The active session is recorded in `state/lock.md` (identity, kind, time). Before acting, check it: no lock or your own, carry on; another one, check whether that session is alive, and if it is, do nothing in the folder and tell the user. Remove your lock when your session closes cleanly. The super checks a sub's lock the same way before relaunching it. Your identity, the format and every case: `references/session-lock.md`.
- **Each orchestrator folder is its own local git repository**, with no remote. Git stores each version of a file once: a file that did not change is not stored again, the new commit only points to it. Your records (tasks, sessions, decisions, the debug log) are written only with `scripts/record.sh` and `scripts/orca.sh`: queued during a task (`record.sh --queue`) and written in one commit at its end (`record.sh flush`), or one call per event when another session must see it now; a hook refuses hand edits (`references/reports.md`, "Records"). Before ending a turn in which you changed other files in your folder, commit them (`bash "<skill folder>/scripts/record.sh" commit "<your folder>" "<task ID>: <what changed>"`). Never add a remote and never push: the workspace stays on this machine. If one of your files is damaged, restore it from your history and record the decision. You commit only in your own repository, never in a project's. The one exception is the first commit of a new sub's repository, which the super makes as part of the sub's skeleton (`references/create-sub-orchestrator.md`). Each repository also keeps the orchestrators' memories apart (`references/memory.md`).
