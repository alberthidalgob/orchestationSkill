# Create a sub-orchestrator

Only the super-orchestrator does this.

## Steps

1. **Confirm with the user**, except in autonomous mode:
   - the project it manages and its path (one sub per project),
   - the sub's name: the project's name in kebab-case,
   - read permission for that project.
2. **Create the subfolder** `<root>\<name>\` with:
   - `.orchestrator.json` (template below),
   - `CONTEXT.md` (template below),
   - a `reports\` folder,
   - a `memory\` folder (`memory.md`).
3. **Record the decision** in your report.
4. **Launch the sub's session:**
   ```
   orca orchestration worker-start --spec "<specification>" --worktree path:<subfolder path> --agent <agent> [--model <id> [--effort <level>]] --json
   ```
   The agent comes from the `sub` role in "Choosing the agent" (`SKILL.md`). It must load this skill: today, `claude`.
   To verify in the first real run: if Orca rejects the path because it is not a workspace, first register the folder as an Orca workspace (see the `orca-cli` skill).
5. **First message to the sub:** its role, that it reads `CONTEXT.md`, that it onboards into the project (`project-onboarding.md`), and its initial task with the template in `task-spec.md`.

After the skeleton is created, the folder belongs to the sub. The super no longer edits it.

## `.orchestrator.json` template (sub)

```json
{
  "level": "sub",
  "name": "<kebab-name>",
  "parent": "<path of the super's folder>",
  "projects": [
    {
      "name": "<project>",
      "path": "<repo path>",
      "worktrees": "<worktrees path, if any>"
    }
  ],
  "reports": "reports",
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

The `projects` list of a sub always has exactly one element. It stays a list so the format matches the super's.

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
