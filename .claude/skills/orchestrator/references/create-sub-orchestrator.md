# Create a sub-orchestrator

Only the super-orchestrator does this.

## Steps

1. **Confirm with the user:**
   - the project it manages and its path (one sub per project),
   - the sub's name: the project's name in kebab-case,
   - read permission for that project,
   - the sub folder's own icon from `templates/gallery/` or a PNG the user chose, following [Icons at registration](workspace-setup.md#icons-at-registration). The gallery's `pick-icon.mjs --role sub` gives the sub role icon as a suggestion.

   In autonomous mode you may create a sub without asking **only if its project is already in your `projects` list**. Reading a project that is not in the list always needs the user's OK (critical rule 5), even in autonomous mode.
2. **Create the sub's folder** with one call, which also does step 4:
   ```
   bash "{skill folder}/scripts/create-sub.sh" "{workspace}" "{sub name}" "{project path}" ["{project name}"] --icon "{absolute PNG path}"
   ```
   In autonomous mode or with the owner's approval for automatic icons, use `--icon auto`. In other cases, show the picker suggestion and confirm it with the owner. Automatic selection uses the sub name and project name and prints its choice. If Node.js is unavailable or the picker fails, the script uses Orca's default and reports why the icon is pending.

   Pass `--no-icon` when the user explicitly chooses the default or defers selection. A supplied PNG must be a real PNG of at most 256 KiB. An already staged `icon.png` is kept: if a different PNG is supplied, the script keeps the existing artwork and marks the icon selection as pending. Use `--no-register` if registration must wait, and complete step 4 before launch. The script writes missing skeleton files, commits only the skeleton paths it newly wrote (a rerun leaves unrelated staged changes alone) and lists what it wrote and kept. Then fill the purpose in `CONTEXT.md` and, if the user chose agents for this project, adjust the inherited `agents` block. For a manual setup, create the same files in `<workspace>\subs\<name>\`:
   - `.orchestrator.json` (template below). Write Windows paths with forward slashes or doubled backslashes, and check that the file parses after writing it (`workspace-setup.md`, step 7),
   - `CONTEXT.md` (template below),
   - `AGENTS.md` and `CLAUDE.md`: copies of `templates/AGENTS.md` (the role rules) and `templates/CLAUDE.md` (which imports it; the import is inside the sub's folder, so it asks nothing). The sub needs its own copies: as its own git repository, some agents stop looking at its root, and Claude Code does not follow the workspace's import from it (`agent-support.md`),
   - `.claude\settings.json`: a copy of `templates/claude-settings.json`, which turns off Claude Code's automatic memory and reloads the sub's memory at every session start and compaction (`memory.md`, "When to read"). It must be in the sub's own folder: the workspace's copy does not reach subfolders (verified). Add the equivalent setting of every other agent that can run the sub and has a memory (`agent-support.md`),
   - `.agents\hooks.json`: a copy of `templates/agy-hooks.json` with `<skill folder>` replaced by the absolute path of this skill's folder (forward slashes), so an Antigravity session reloads the sub's memory at each turn (`memory.md`). `create-sub.sh` fills the bash path too: Git Bash's resolved path on Windows, `bash` elsewhere. Check that the file parses. Add it even if the sub runs on Claude today: the agent of a sub can change (`references/context.md`),
   - empty `state\`, `reports\` and `memory\` folders (layout in `workspace-setup.md`),
   - `.gitignore` with `views/`, `state/resume/`, `state/.launch.lock/`, `state/launches/` and `state/continuation/` (the usage-limit state, never committed) and `state/.statusline.cache*` (the status line cache),
   - `.gitattributes` with `* text=auto eol=lf`,
   - the selected `icon.png` at the folder root, included in the skeleton commit before registration,
   - its own local git repository: `git init`, with no remote, and a first commit of the skeleton. This commit is part of the skeleton, the only thing the super writes in a sub's folder; after it, only the sub commits there. The super's repository ignores `subs/`, so the two never mix, and each keeps its own Claude Code memory space (`memory.md`).

   If `subs\<name>\` already exists, reuse its folder and icon. Check its existing Orca entry in step 4, then relaunch its session in step 5.
3. **Record the decision** in your report, including the selected image or explicit default/deferred choice. Complete the icon status after step 4 and before launch.
4. **Register the sub's folder in Orca as a folder workspace.** Orca only knows the folders registered in it: a folder inside a registered workspace is not one (`--worktree path:<folder>` answers `selector_not_found`).
   ```
   bash "{skill folder}/scripts/orca.sh" "{your folder}" repo add --path "{sub folder path}" --kind folder
   ```
   Then give the entry its own name, so it is not confused with the project's entry (both would be called `<project>`):
   ```
   bash "{skill folder}/scripts/orca.sh" "{your folder}" project setup-update --setup "{repo id from the answer}" --display-name "sub · {name}"
   ```
   Check the script's `Orca repoIcon` line, or run `orca.sh "{your folder}" repo show --repo "id:<repo id>"` for a manual setup or an existing registration. Record the result in the decision, including any pending fallback, using [Icons at registration](workspace-setup.md#icons-at-registration). Resolve registration failures before launch. Keep the workspace registered as a folder even if the icon needs the settings picker.
5. **Launch the sub as an independent session** in that folder, so it starts there and finds its own `.orchestrator.json` first. A sub is not a worker: it has no Dispatch and no Task, and it stays open between tasks (D0-3):
   ```
   bash "{skill folder}/scripts/launch.sh" "{your folder}" --independent --spec-file "{spec file}" --agent "{agent}" --worktree "path:{sub folder path}" --model "{model of its tier}" [--effort "{level}"]
   ```
   - `--independent` runs `orca agent launch ... --surface terminal` through the same usage check, launch lock and unknown-model retry as a worker. It takes only `--agent`, `--worktree`, `--spec-file` (sent as `--prompt`) or `--prompt`, `--model` and `--effort`: any `worker-start`-only flag (`--keep-open` included, which a terminal agent does not need) is refused with exit 2. The session stays open until the user closes it. A worker keeps `worker-start` (`references/orca-commands.md`).
   - On success the script prints `session: term=<handle> pane=<paneKey> op=<operationId>` and then `session-id: <id>` or `session-id: pending (orca agent list --worktree <sel>)`: Orca gives the ID only once the agent first reports, and the script looks it up by pane key for about 20 s. Record in `state/sessions.md` the ID as `orca_session_id:<id>` (or `pending`, to fill in later with `bash "{skill folder}/scripts/session.sh" pane "<paneKey>" "<worktree>"`), the terminal handle and the pane key. If the reply is lost, the script prints the `operationId` and the exact `--retry-launch` command: run that, never a fresh launch (`references/orca-failures.md`).
   - Use absolute paths; never `cd` into the sub's folder (`SKILL.md`).
   - Everything the sub needs at start goes **inside the specification** (`--spec-file`). Later messages go to its session ID (`references/communication.md`, "Messages to subs").
   - Write the specification to `reports\tasks\<id>\spec-<sub name>.md` in your folder and pass it with `--spec-file`, so quotes and accents need no escaping and the specification sent stays on record.
   - The agent and its tier (`standard`; `strong` only for one step: design, a hard plan, or the analysis of a failure) come from the `sub` role in `agents-and-tiers.md`, and the model from that agent's `tiers` block. The agent must load this skill (`agent-support.md`).
   - Never launch the sub in the super's folder and ask it to change directory: its role comes from the nearest `.orchestrator.json` to where the session starts, so it would start as a super.
   - An old sub that still has a Dispatch keeps working as before; the user moves it to an independent session at its next task boundary.
6. **First message to the sub:** its role, that it reads `CONTEXT.md`, that it onboards into the project (`project-onboarding.md`), and its initial task with the template in `task-spec.md`. Tell it also the routing rule: before it asks or reports it runs `pile.sh focus "<its folder>"` (unknown or stale counts as out of focus), and out of focus it puts the question or the full report in the pile and ends the turn with an `ask` or one `worker_done` with the pile ID, never by staying idle (`pile.md`, "Closing a turn: worker_done or ask"). A sub started independently has no Dispatch, so it has no preamble commands: it sends those to the super as mail (`communication.md`, "Messages to subs").

After the skeleton is created, the folder belongs to the sub. The super no longer edits it.

**Checked:** a Claude Code session started in a sub's folder loads its own `AGENTS.md` and `CLAUDE.md`. The skill is found if it is installed for the user in the agent's skills folder (`agent-support.md`).

**Checked:** `orca repo add --kind folder` accepts a folder nested in another registered folder workspace. Such a folder is a project root for Orca, and its entry cannot be removed from the CLI (`orca worktree rm` answers "Cannot delete the project root workspace"): the user removes it in the Orca app (remove the project), which forgets the entry and keeps the folder. Closing a sub does not need it: the entry stays for the next session.

## `.orchestrator.json` template (sub)

```json
{
  "level": "sub",
  "name": "<kebab-name>",
  "projects": [
    {
      "name": "<project>",
      "path": "<repo path>"
    }
  ],
  "language": { "conversation": "<copied from the super>", "files": "<copied from the super>" },
  "debug": "<copied from the super>",
  "short_path": "<copied from the super: true | false, default true>",
  "limits": { "parallel_workers": "<copied from the super, or set for this project>" },
  "tiers": "<copied from the super: one block per agent>",
  "agents": {
    "default": { "agent": "<agent id>" },
    "spec": { "agent": "<agent id>", "tier": "<light | standard | strong, optional>" },
    "test": { "agent": "<agent id>" },
    "code": { "agent": "<agent id>" }
  },
  "blind": "instructed",
  "review": { "phases": ["spec", "code"] },
  "tests": {
    "status": "<pending | onboarded | none: checked, the project has no tests yet>",
    "group_command": "<command that runs one group; {group} is replaced by the group's name>",
    "all_command": "<command that runs all the tests>",
    "integration": "<optional: how to run this project together with the projects it has contracts with>",
    "groups": {
      "<GROUP>": "<document that defines the group>"
    },
    "test_paths": ["<paths with tests, which the code session cannot see>"],
    "test_docs": [
      {
        "path": "<document that describes tests, which the code session cannot see>",
        "visible_sections": ["<behavior sections the code session may read; empty if none>"]
      }
    ]
  },
  "promotion": {
    "status": "<pending | onboarded | none>",
    "system": "<openspec | speckit | own | none>",
    "docs": "<how the project adds or updates documentation>",
    "tests": "<how the project adds new tests>",
    "harness": "<command of the project's quality harness>"
  }
}
```

The `agents` block is optional. It sets the agents of this project's worker sessions and overrides the super's block (see `agents-and-tiers.md`). The skeleton inherits the super's `agents` block when it has one; the super adjusts it only if the user chose agents for this project.

`blind` is `instructed` by default (`blind-tests.md`, "Blind mode"); the user can set it to `off` for this project. The super creates the `tests` and `promotion` blocks empty. The sub fills them in during project onboarding (`project-onboarding.md`).

The super copies `language`, `debug`, `short_path`, `limits`, `tiers`, `agents` and `review` from its own file when it creates the skeleton (`create-sub.sh` copies `short_path`; without it the sub takes the default `true`, the short path of `sdd-cycle.md`) (without a `review` block the sub gets the default phases `spec` and `code`), because the sub never reads the super's folder (critical rule 5). If the user changes them later, the super sends the new values to each sub, which updates its own file.

The project's worktrees are created and kept by Orca, so the file holds no worktree path.

The `projects` list of a sub always has exactly one element. It stays a list so the format matches the super's.

There is no path to the super in the file: the sub's super is the nearest `.orchestrator.json` above the sub's own folder. That way the workspace can be moved without editing the subs.

## `CONTEXT.md` template

```markdown
# <sub name>

## Purpose
What this sub manages and why it exists.

## Project
- <project>: <repo path>. <Short description.>

## Relation to other projects
Only the project's name and the agreed interface or contract.
Never handles or contact details of other subs: everything goes through the super.

## Initial task
Reference to the specification sent by the super.
```
