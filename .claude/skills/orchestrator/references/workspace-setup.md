# Workspace setup

The **workspace** is the folder where the super-orchestrator lives: its `CLAUDE.md`, its `.orchestrator.json`, its reports, its memory, and one subfolder per sub-orchestrator. Do this when the user asks to set up or start the orchestrator and there is no workspace yet (no `.orchestrator.json` up from the working directory).

**Everything is local.** The workspace lives on this machine only: it is never pushed, synced or uploaded, and it needs no remote. On another machine the user sets up another workspace; the state of one does not travel to the other.

## Layout

```
<workspace>\                     the super: a local git repository, no remote
├── .git\ · .gitignore            ignores subs/ (each sub has its own repository) and the usage-limit state (state/resume/, .launch.lock/, launches/, continuation/)
├── AGENTS.md · CLAUDE.md         the role rules; here CLAUDE.md is a full copy of AGENTS.md, with no import (agent-support.md)
├── .orchestrator.json            level: super, projects, agents
├── .claude\settings.json         automatic memory off, and the reload hook (memory.md)
├── state\                        open now: lock, tasks, issues, notes, focus, sessions
├── reports\                      history, append-only: index, decisions, issues, notes, tasks
├── memory\                       what was learned: contracts, signals, lessons
└── subs\
    └── <project>\                one sub per project: its own local git repository
        ├── .git\ · .gitignore    ignores views/ and the usage-limit state (state/resume/, .launch.lock/, launches/, continuation/)
        ├── AGENTS.md · CLAUDE.md its own copies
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

1. **Check that the skill is installed for the user** in the skills folder of every agent that will run orchestrators: `~/.claude/skills/orchestrator` for Claude Code, and the folders in `agent-support.md` for the others. Without it, sessions opened in the workspace would not load the skill. If it is missing, tell the user and show the install command from the skill's README (a junction or symlink to the skill's repository). Do not continue until it exists. The scripts need only bash, git, awk, sed and grep. Python may be missing (it is on many Windows machines): never assume it; use bash or node for a one-off edit.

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

   Before reusing a path, run `orca repo list --environment local --json` and show the owner entries whose folders no longer exist. With the owner's OK, find the matching setup ID in `orca project setups --host local --environment local` and remove the entry with `orca project setup-delete --setup "<setup-id>" --environment local`.

4. **Ask for the two languages:**
   - the **conversation** language: the one the orchestrators use to talk to the user (default: the language the user is writing in now),
   - the **files** language: the one for every file and every message between sessions (reports, notes, issues, specifications, commits). Default: English.

5. **Ask for the projects** the super may read: a name (kebab-case) and a local path for each. The list can be empty; projects can be added later. Check that each path exists. Adding a project is giving read permission, so it is the user's decision. Then add each one as in "Adding a project" below.

6. **Ask for the agents per role**, or use the defaults of the template (`claude` for every role). Mention that different agents for the test and code sessions make blind tests more independent. Ask for the limits too, or keep the template's (`open_subs`, `parallel_workers`).

7. **Create the workspace:**
   - `AGENTS.md`: a copy of `templates/AGENTS.md` (the role rules). `CLAUDE.md`: **another full copy of `templates/AGENTS.md`, not `templates/CLAUDE.md`**. Every sub's session also reads the workspace's `CLAUDE.md`, because it is in a parent folder; an `@AGENTS.md` import there points outside the sub's repository, and Claude Code stops the sub at start to ask whether to allow it. With the rules written in full there is nothing to import. Subs keep `templates/CLAUDE.md`: their import stays inside their own folder,
   - `.orchestrator.json`: from `templates/orchestrator.example.json`, with the languages, projects, agents and limits chosen. In JSON a Windows path needs forward slashes (`C:/Git/x`) or doubled backslashes (`C:\\Git\\x`); a single backslash makes the file invalid. After writing it, check that it parses (`node -e`, `jq` or PowerShell `ConvertFrom-Json`, whichever is there),
   - `.claude\settings.json`: a copy of `templates/claude-settings.json`, which turns off Claude Code's automatic memory in the workspace and reloads the memory files at every session start and compaction (`memory.md`, "When to read"). The setup renders it with `bash "<skill folder>/scripts/render.sh" templates/claude-settings.json "<out>"`, which writes the absolute paths of bash and of the skill folder wherever it is installed,
   - `.agents\hooks.json`: as for a sub (`create-sub-orchestrator.md`, step 2), so the super can also run on Antigravity,
   - empty `state\`, `reports\`, `memory\` and `subs\` folders; each of `state\`, `reports\` and `memory\` gets an empty `.keep` file so git keeps it (as `create-sub.sh` does for a sub); `subs\` stays empty because it is ignored,
   - `.gitignore` with `subs/`, `state/resume/`, `state/.launch.lock/`, `state/launches/` and `state/continuation/` (the usage-limit state, never committed), `state/.statusline.cache*` (the status line cache) and `*.stackdump` (crash dumps that Git Bash leaves on Windows),
   - `.gitattributes` with `* text=auto eol=lf`, so commits print no line-ending warnings on Windows,
   - a local git repository: `git init`, with no remote.

8. **Register it in Orca** as a folder workspace: `bash "{skill folder}/scripts/orca.sh" "{workspace}" repo add --path "{workspace}" --kind folder`, then name the entry `super · orchestrator` (`orca.sh "{workspace}" project setup-update --setup "<repo id>" --display-name "super · orchestrator"`), so it stands apart from the projects and the subs. Orca may list it as `git` instead, because the workspace is a git repository; that is harmless. If Orca is not available, say so: the user can still open Claude Code there by hand, but sessions cannot be launched (see `SKILL.md`).

9. **Record the setup** as the first decision in the new workspace's `reports\decisions.md` (path, projects, agents, decided by the user), and the first lines of `reports\index.md`. Then make the first commit of the workspace's repository.

10. **Open the super for the user**, only after everything above is committed: the setup session writes nothing in the workspace after the super starts. Recommended: **as an Orca bot**, with items and buttons for the user's decisions and its card in Activity. The user creates the bot in Orca and names it; then follow "Setting it up" in `super-bot-setup.md`. Otherwise, as a terminal, so its session has a terminal handle for its lock (`SKILL.md`):

    ```
    bash "{skill folder}/scripts/orca.sh" "{workspace}" agent launch --agent "{super agent}" --worktree "path:{workspace}" --model "{resolved model}" --effort "{resolved effort}" --surface terminal --focus
    ```

    Resolve the agent from `agents.super.agent`, then `agents.default.agent`. Resolve the tier from `agents.super.tier`, default `standard`, and take `model` and optional `effort` from `tiers[agent][tier]`. Omit `--effort` when absent. In `.orchestrator.json`, `agents.sub.tier` defaults to `standard`: a sub uses `strong` for one step at a time (`agents-and-tiers.md`).

    Tell the user that this new session is the super-orchestrator, and that the current session is not: its role comes from where it was started. If Orca is not available, tell the user to open Claude Code in the workspace by hand.

    - **Offer the status plugin** for a super bot. Orca's chat views show no status line. The optional `orchestrator-status` plugin shows the state in Orca's status bar and in a panel. Find the skill's checkout with `git -C "{skill folder}" rev-parse --show-toplevel`. The plugin is in its `orca-plugin/orchestrator-status/` folder. Without a checkout, point the user to that folder in the skill's repository and its README, and skip the steps below.
      1. Show the user what it asks for: `bash "{skill folder}/scripts/orca.sh" "{workspace}" plugin inspect "<checkout>/orca-plugin/orchestrator-status" --json`. Explain its execution and capabilities in plain words.
      2. With the user's OK, request a folder install: `bash "{skill folder}/scripts/orca.sh" "{workspace}" plugin install "<checkout>/orca-plugin/orchestrator-status" --json`. Use the absolute checkout path. Orca answers `approval_required` (exit 3) with the approval command and its fingerprint.
      3. Give the user that approval command to run. Never run `--approve` yourself: the approval is the user's own check of the plugin's access.
      4. Check that `orca.sh "{workspace}" plugin list --json` lists `local.orchestrator-status` with `needsReconsent` false. Never run `plugin update` yourself. The user reviews the new files and runs `orca plugin update local.orchestrator-status`. Orca keeps the existing approval without a prompt when an update asks for no new access, so the user's review is the only check. See the plugin README if a development entry already exists.

      Record the user's choice as a decision. Without the plugin, a Claude bot in chat ends each reply with the short line (`pile.md`).

## Adding a project

Done by the super, at setup or later, always with the user's OK (it gives read permission).

1. **Add it to `projects`** in the super's `.orchestrator.json`, and record the decision.
2. **Select, stage and verify its icon** using [Icons at registration](#icons-at-registration). Check for an existing Orca entry first. Stage the selected PNG before the first registration when the super is creating the repository. For an existing checkout, use its existing artwork or the Orca settings path.

   **Register the project as a git repository** so Orca can create worktrees:
   ```
   bash "{skill folder}/scripts/orca.sh" "{workspace}" repo add --path "{project path}" --kind git
   ```
   If it is already registered (`orca.sh "{workspace}" repo list`), reuse the entry. In either case, record the verified icon status in the onboarding decision.
3. **Check where Orca creates worktrees.** With Orca's workspace directory set to the folder that holds the projects and nesting on, a new worktree lands inside the project's own folder (`<project>\<name>`) and shows up there as an untracked folder. Create one throwaway worktree and look at its path:
   ```
   bash "{skill folder}/scripts/orca.sh" "{workspace}" worktree create --name location-check --repo "path:{project}" --setup skip --no-parent
   bash "{skill folder}/scripts/orca.sh" "{workspace}" worktree rm --worktree "path:{path from the answer}" --force --delete-branch
   ```
   If the path is inside the project, move the project's worktrees out, with the user's OK. Orca's CLI sets it per project:
   ```
   bash "{skill folder}/scripts/orca.sh" "{workspace}" project setup-update --setup "{repo id}" --worktree-base-path "{folder outside the projects}"
   ```
   The repo id is the `id` in `orca.sh "{workspace}" repo show --repo "path:<project>"` (`result.repo.id`). The envelope's first `id` identifies the request. Use one shared folder for every project, for example `C:\Git\orca-worktrees`: Orca puts each worktree in `<folder>\<project>\<name>`. Create the throwaway worktree again to check it, then remove it. Record the change as a decision.
4. **No setup script is needed for the orchestrator.** Worktrees of the same repository share Claude Code's automatic memory (verified), so a test session and a code session would share what they remember. The sub turns the memory off itself in every worktree, before starting the worker (`roles/sub.md`, step 4). Earlier alphas used a setup script in Orca for this: it failed on Windows (Orca runs setup scripts with `cmd.exe /c`), and the CLI cannot set it. If a project still has that script from an earlier alpha, ask the user to remove it in the Orca app and set agent startup back to start immediately. A setup script of the project's own (installing dependencies, for example) stays.

## Creating a new project

When the user wants a project that does not exist yet, the super creates its empty repository, with the user's OK on its name, path and remote. This is the one exception to critical rule 3: the super writes outside its folder only to create the repository, and never adds code.

1. `git init -b "<default branch>" "<path>"`, then an empty first commit (`git -C "<path>" commit --allow-empty -m "Initial commit"`), so the default branch exists for worktrees.
2. A remote only if the user asks for one: `gh repo create <owner>/<name> --private --source <path> --push`. Secrets never go in it.
3. Add it as in "Adding a project". For a selected file icon, copy it to the new root as `icon.png` and commit it locally before `repo add`. Record the icon status, then create its sub (`create-sub-orchestrator.md`). Its onboarding is that of an empty project (`project-onboarding.md`).

## Icons at registration

- **Select the icon.** Preserve a user-selected icon, existing artwork or a GitHub avatar the user wants to keep. With Node.js installed, `node "{skill folder}/templates/gallery/pick-icon.mjs" "<project name>" ["<description>"]` prints a suggestion from the gallery's `catalog.json` (keyword match, no model call). Use `--role super|sub|worker` to print a role icon. For sub creation in autonomous mode or with the owner's approval for automatic icons, pass `--icon auto`. Otherwise, show the suggestion and confirm it with the owner, or offer the PNGs in `templates/gallery/` if Node.js is unavailable. Record an explicit decision to keep Orca's default if the owner declines a picture. Select the sub's icon independently of the managed project's icon.
- **Stage before the first add.** For a new project or sub folder with a selected file icon, copy the PNG (up to 256 KiB) to the exact registration root as `icon.png` and include it in the setup commit. Preserve any existing `icon.png`. For a GitHub avatar or default choice, omit the copy. For an existing checkout outside the super's workspace, preserve the checkout and use the settings path if needed. For an already registered entry, keep its icon and skip staging and re-registration.
- **Verify after registration.** Run `orca.sh "{workspace}" repo show --repo "id:<repo id>"` and inspect `result.repo.repoIcon`. A staged root PNG should report `type: image`, `source: file` and `label: icon.png`. Other checkout images can take precedence. When preserving a GitHub avatar, check the project card if the field omits the automatically displayed avatar. Record the selection, repo ID and observed status in the onboarding decision. Include the actual source and label when present, or record the default choice, or mark the icon pending with the reason and next action. Missing, unexpected or unreadable metadata leaves the selected icon unverified.
- **Use Orca's project settings when file detection is unavailable or the selected image was missed.** In the registered entry's settings, have the user choose the desired PNG (up to 256 KiB) using the project icon picker. Offer the gallery; keep any existing icon until the user approves a change. The desktop picker and repo update path are present in Orca 1.4.272. Re-run `repo show` afterwards and record the result. If the settings change or verification is still pending, carry that status in the onboarding decision.

**Observed:** a root `icon.png` on Git registration in Orca 1.4.266. The installed Orca 1.4.272 registration implementation calls the same local file detector for both `--kind git` and `--kind folder` and reuses existing registrations before detection. The detector checks PNG and WebP candidates up to 256 KiB, including root `icon.png`. Detection can differ by execution host, so verify each registered entry.

## Colours

- **Colour:** Orca's entries take a colour in the app; no CLI sets it. The setup can suggest one per role from Orca's badge palette: grey `#737373`, red `#ef4444`, orange `#f97316`, yellow `#eab308`, green `#22c55e`, teal `#14b8a6`, violet `#8b5cf6`, pink `#ec4899` (for example red for the super, orange for the subs, the same as the status line).

## Later changes

- **Remove a project:** edit the super's `.orchestrator.json` with the user's OK, and record it as a decision. Close its sub's session first; its folder stays unless the user decides otherwise.
- **Change the languages or the limits:** edit the super's `.orchestrator.json` with the user's OK, and send the new values to every sub, which copies them into its own file.
- **Turn the short path off or on:** `"short_path": false | true` in the super's `.orchestrator.json` (default `true`: a sub verifies a small diff itself instead of starting a review worker; `sdd-cycle.md`, "Short path"). With the user's OK, record it as a decision and send the value to every sub, which copies it into its own file; `create-sub.sh` copies it into a new sub's file.
- **Move the workspace:** close every sub first, move the folder, register the new paths in Orca (the workspace and each sub's folder), and remove the old entries once it is confirmed that removing an entry does not delete the folder (`create-sub-orchestrator.md`). The subs' files need no change: they find their super by walking up.
- **Upgrade an existing workspace:** a workspace and its subs made before the status line cache have no `state/.statusline.cache*` line in their `.gitignore`. Add it by hand to the workspace's and to each sub's `.gitignore`. Without it the cache shows as an uncommitted change, though Health ignores it. Add `*.stackdump` the same way.
