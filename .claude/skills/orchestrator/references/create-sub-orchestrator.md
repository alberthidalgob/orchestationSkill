# Create a sub-orchestrator

Only the super-orchestrator does this.

## Steps

1. **Confirm with the user:**
   - the project it manages and its path (one sub per project),
   - the sub's name: the project's name in kebab-case,
   - read permission for that project.

   In autonomous mode you may create a sub without asking **only if its project is already in your `projects` list**. Reading a project that is not in the list always needs the user's OK (critical rule 5), even in autonomous mode.
2. **Create the sub's folder** `<workspace>\subs\<name>\` with:
   - `.orchestrator.json` (template below),
   - `CONTEXT.md` (template below),
   - `.claude\settings.json`: a copy of `templates/claude-settings.json`, which turns off Claude Code's automatic memory. It must be in the sub's own folder: the workspace's copy does not reach subfolders (verified),
   - empty `state\`, `reports\` and `memory\` folders (layout in `workspace-setup.md`),
   - `.gitignore` with `views/`,
   - its own local git repository: `git init`, with no remote, and a first commit of the skeleton. This commit is part of the skeleton, the only thing the super writes in a sub's folder; after it, only the sub commits there. The super's repository ignores `subs/`, so the two never mix, and each keeps its own Claude Code memory space (`memory.md`).

   If `subs\<name>\` already exists, the sub exists: do not create it again, relaunch its session (step 5).
3. **Record the decision** in your report.
4. **Register the sub's folder in Orca as a folder workspace.** Orca only knows the folders registered in it: a folder inside a registered workspace is not one (`--worktree path:<folder>` answers `selector_not_found`).
   ```
   orca repo add --path <sub folder path> --kind folder --json
   ```
5. **Launch the sub's session** in that folder, so it starts there and finds its own `.orchestrator.json` first:
   ```
   orca orchestration worker-start --spec-file <spec file> --worktree path:<sub folder path> --keep-open --agent <agent> [--model <id> [--effort <level>]] --json
   ```
   - `--keep-open` is required: without it, Orca closes the sub as soon as it reports its first task. The sub must stay open for the next ones. Its dispatch ID, in the receipt, identifies it in its lock (`SKILL.md`).
   - Write the specification to `reports\tasks\<id>\spec-<sub name>.md` in your folder and pass it with `--spec-file`, so quotes and accents need no escaping and the specification sent stays on record.
   - The agent comes from the `sub` role in "Choosing the agent" (`SKILL.md`). It must load this skill: today, `claude`.
   - Never launch the sub in the super's folder and ask it to change directory: its role comes from the nearest `.orchestrator.json` to where the session starts, so it would start as a super.
6. **First message to the sub:** its role, that it reads `CONTEXT.md`, that it onboards into the project (`project-onboarding.md`), and its initial task with the template in `task-spec.md`.

After the skeleton is created, the folder belongs to the sub. The super no longer edits it.

**Verified (2026-11-08):** a Claude Code session started in a subfolder loads the `CLAUDE.md` of the parent folders, also outside a git repository, so the sub gets the workspace's `CLAUDE.md`. The skill is found if it is installed for the user (`~/.claude/skills/orchestrator`) or in a `.claude/skills/` of the same repository.

**To verify in the first real run:** that `orca repo add --kind folder` accepts a folder nested in another registered workspace, and what removing a folder workspace entry from Orca does to the folder when the sub is closed. Never remove it before checking that it only removes the entry.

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
  "limits": { "parallel_workers": "<copied from the super, or set for this project>" },
  "agents": {
    "default": { "agent": "<agent id>" },
    "spec": { "agent": "<agent id>", "model": "<model id, optional>", "effort": "<level, optional>" },
    "test": { "agent": "<agent id>" },
    "code": { "agent": "<agent id>" }
  },
  "tests": {
    "group_command": "<command that runs one group; {group} is replaced by the group's name>",
    "all_command": "<command that runs all the tests>",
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
    "system": "<openspec | speckit | own | none>",
    "docs": "<how the project adds or updates documentation>",
    "tests": "<how the project adds new tests>",
    "harness": "<command of the project's quality harness>"
  }
}
```

The `agents` block is optional. It sets the agents of this project's worker sessions and overrides the super's block (see "Choosing the agent" in `SKILL.md`). The super fills it only if the user chose agents for this project; otherwise it leaves it out.

The super creates the `tests` and `promotion` blocks empty. The sub fills them in during project onboarding (`project-onboarding.md`).

The super copies `language` and `limits` from its own file when it creates the skeleton, because the sub never reads the super's folder (critical rule 5). If the user changes them later, the super sends the new values to each sub, which updates its own file.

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
