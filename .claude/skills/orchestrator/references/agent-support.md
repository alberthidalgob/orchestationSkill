# Agents

The skill is not tied to one agent. Everything that changes from one agent to another is here: which file it reads its instructions from, where it finds skills, how its automatic memory is turned off, and whether it can delegate to cheaper models. The rest of the skill speaks only of roles and tiers.

## Who can be what

- **An orchestrator (super or sub)** must run an agent that loads this skill and reads `AGENTS.md` (or its own instruction file). An agent that does not would not know its role.
- **A worker** can run any agent enabled in Orca. Its task specification always names the project's rule files it must read, whatever its agent.

## Per agent

| | Claude Code | Antigravity | Codex |
|---|---|---|---|
| **Orca agent id** | `claude` | `antigravity` | `codex` |
| **CLI Orca launches** | `claude` | `agy` (Orca runs `agy --dangerously-skip-permissions --prompt-interactive ...`) | `codex` |
| **Instruction file** | `CLAUDE.md`. Ours only imports `AGENTS.md` (`@AGENTS.md`) | `AGENTS.md` or `GEMINI.md` | `AGENTS.md` |
| **Looks for instruction files** | From the working directory up to the root of the disk | From the working directory up to the root of the git repository | — |
| **User-level skills** | `~/.claude/skills/` | `~/.gemini/config/skills/` | `~/.codex/skills/` or `~/.agents/skills/` |
| **Project-level skills** | `.claude/skills/` | `.agents/skills/` | `.agents/skills/` |
| **Automatic memory** | Per folder, kept in `~/.claude/projects/`. Off with `.claude/settings.json`: `{ "autoMemoryEnabled": false }`, or the environment variable `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` | Knowledge items in `~/.gemini/antigravity/knowledge/` | — |
| **Delegate reading to a cheaper model** | Yes: subagents with their own model | — | — |
| **Can be an orchestrator** | Yes | To verify | To verify |
| **Status** | Verified (Claude Code 2.1.319) | From its own documentation, not tested | Not installed, nothing verified |

`—` means not known yet. Fill it in when it is verified, and say how.

### Verified facts about Claude Code

- A session loads the `CLAUDE.md` of every parent folder, with or without git. But an `@import` inside a parent's `CLAUDE.md` is not followed from a separate git repository below it. That is why every orchestrator folder has its own `AGENTS.md` and its own `CLAUDE.md` importing it.
- Inside one git repository, the root and all its subfolders share one automatic memory. Separate repositories get separate memories. Worktrees of one repository share the main repository's memory.
- `autoMemoryEnabled: false` turns the memory off for that folder only; subfolders need their own copy. `--settings '{"autoMemoryEnabled":false}'` and `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` do it for one launch.

### Known about Antigravity

- Orca needs its CLI, `agy`, on the PATH. The desktop app alone is not enough: with only the app installed, Orca's launch fails with "agy is not recognized" (verified).
- **Installing `agy`** (from the alpha, 2026-11-16): on Windows, in PowerShell (not in Git Bash, and not through an agent's `!` prefix, which runs bash): `irm https://antigravity.google/cli/install.ps1 | iex`. It installs to `%LOCALAPPDATA%\agy\bin` and adds it to the user's PATH. Then run `agy` once to log in, and restart Orca so it sees the new PATH. Installing it is the user's action.
- **Before choosing Antigravity for any session,** check `where agy` (Windows) or `command -v agy`. A launch without it leaves a worktree with no agent, which the sub has to remove.
- It walks up only to the repository root, so a sub (its own git repository) does not see the workspace's `AGENTS.md`: it needs its own copy, which every sub has.

## What the skill does with this

- **Every orchestrator folder** (the workspace and each sub) has `AGENTS.md` with the role rules, a `CLAUDE.md` that imports it, and the settings that turn off the automatic memory of every agent that has one and can run there.
- **The skill is installed for each agent the user runs orchestrators with**, linked to the same folder, so there is one copy to update (README).
- **Turning off the memory of worker sessions** in a project's worktrees is done by the sub, in each worktree, before it starts the worker (`SKILL.md`, sub step 4), for each agent that has a memory.

## Pending

- Antigravity: verify skill discovery, instruction files in a sub, and how to turn off its knowledge items.
- Codex: install it, then verify the same, and fill in its column.
