# Workspace setup

The **workspace** is the folder where the super-orchestrator lives: its `CLAUDE.md`, its `.orchestrator.json`, its reports, its memory, and one subfolder per sub-orchestrator. Do this when the user asks to set up or start the orchestrator and there is no workspace yet (no `.orchestrator.json` up from the working directory).

**Everything is local.** The workspace lives on this machine only: it is never pushed, synced or uploaded, and it needs no remote. On another machine the user sets up another workspace; the state of one does not travel to the other.

## Layout

```
<workspace>\                     the super: a local git repository, no remote
├── .git\ · .gitignore            ignores subs/ (each sub has its own repository)
├── CLAUDE.md                     loads this skill with the role from .orchestrator.json
├── .orchestrator.json            level: super, projects, agents
├── .claude\settings.json         Claude Code's automatic memory off (memory.md)
├── state\                        open now: lock, tasks, issues, notes, focus, queue, sessions
├── reports\                      history, append-only: index, decisions, issues, notes, tasks
├── memory\                       what was learned: contracts, signals, lessons
└── subs\
    └── <project>\                one sub per project: its own local git repository
        ├── .git\ · .gitignore    ignores views/
        ├── .orchestrator.json    level: sub, its project, tests, promotion
        ├── .claude\settings.json its own copy: the workspace's does not reach it
        ├── CONTEXT.md · PROJECT-MAP.md
        ├── state\                lock, tasks, issues, notes, sessions, branches
        ├── reports\              index, decisions, issues, notes, tasks
        ├── memory\               signals, lessons
        └── views\                views of mixed documents, regenerated per change (project-onboarding.md)
```

- **`state\`** holds what is open now, updated in place. Read it first: it says what is going on.
- **`reports\`** is the history: entries are only added (`reports.md`).
- **`memory\`** is what the orchestrator knows: rebuilt from signals, read at session start (`memory.md`).
- **One file per kind** of record (tasks, decisions, issues, notes...), never mixed (`reports.md`).
- Subs live in `subs\`, never next to the super's folders, so a project's name can never clash with `state`, `reports` or `memory`.
- **Each orchestrator folder is its own local git repository** (`SKILL.md`): its own history, and its own Claude Code memory space. `views\` stays out of git: it is regenerated from the project and deleted when the change is cleaned up.

## Steps

1. **Check that the skill is installed for the user**: `~/.claude/skills/orchestrator` must exist. Without it, sessions opened in the workspace would not load the skill. If it is missing, tell the user and show the install command from the skill's README (a junction or symlink to the skill's repository). Do not continue until it exists.

2. **Ask where to create the workspace**, with a default. Show the default as a full path for this machine:

   ```
   Where do you want the super-orchestrator's folder?
     1. C:\Git\orchestrator-workspace   (default)
     2. Another path (tell me)
   ```

   The default is `C:\Git\orchestrator-workspace` on Windows, and `~/Git/orchestrator-workspace` (written out in full) on macOS and Linux. The user can always choose another path; any path they give goes through the checks below.

3. **Check the chosen path** before creating anything. Refuse it, say why and ask again if:
   - it is inside a project repository (it would mix orchestration state with a project's code),
   - it is inside the skill's own repository,
   - it is inside another workspace (an `.orchestrator.json` exists up from it),
   - it exists and is not empty,
   - it is inside a folder synced to the cloud: OneDrive (on Windows it often holds Documents and Desktop), Dropbox, iCloud Drive, Google Drive or similar. The workspace must stay local, and a sync tool copying files while an orchestrator writes them can corrupt its state.

4. **Ask for the projects** the super may read: a name (kebab-case) and a local path for each. The list can be empty; projects can be added later. Check that each path exists. Adding a project is giving read permission, so it is the user's decision.

5. **Ask for the agents per role**, or use the defaults of the template (`claude` for every role). Mention that different agents for the test and code sessions make blind tests more independent.

6. **Create the workspace:**
   - `CLAUDE.md`: a copy of `templates/CLAUDE.md` from this skill,
   - `.orchestrator.json`: from `templates/orchestrator.example.json`, with the projects and agents chosen,
   - `.claude\settings.json`: a copy of `templates/claude-settings.json`, which turns off Claude Code's automatic memory in the workspace,
   - empty `state\`, `reports\`, `memory\` and `subs\` folders,
   - `.gitignore` with `subs/`,
   - a local git repository: `git init`, with no remote.

7. **Register it in Orca** as a folder workspace: `orca repo add --path <workspace> --kind folder --json`. If Orca is not available, say so: the user can still open Claude Code there by hand, but sessions cannot be launched (see `SKILL.md`).

8. **Record the setup** as the first decision in the new workspace's `reports\decisions.md` (path, projects, agents, decided by the user), and the first lines of `reports\index.md`. Then make the first commit of the workspace's repository.

9. **Tell the user how to start:** open a Claude Code session in the workspace from Orca; that session is the super-orchestrator. The current session is not: its role comes from where it was started.

## Later changes

- **Add or remove a project:** edit the super's `.orchestrator.json` with the user's OK, and record it as a decision. Removing a project whose sub is still open needs the sub closed first.
- **Move the workspace:** close every sub first, move the folder, register the new paths in Orca (the workspace and each sub's folder), and remove the old entries once it is confirmed that removing an entry does not delete the folder (`create-sub-orchestrator.md`). The subs' files need no change: they find their super by walking up.
