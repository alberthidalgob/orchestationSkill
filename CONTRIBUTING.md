# Contributing to orchestationSkill

Operational reference for people and AI agents who change the skill. How the orchestrators work is in [`SKILL.md`](.claude/skills/orchestrator/SKILL.md); what differs between agents is in [`references/agent-support.md`](.claude/skills/orchestrator/references/agent-support.md).

This repository holds **the skill only**. A workspace (`state/`, `reports/`, `memory/`, `subs/`) is runtime state on the user's machine: it never comes here (`.gitignore` guards against it).

---

## Prerequisites

- **Git & GitHub CLI (`gh`)**: commits, tags and pre-releases.
- **Orca and its CLI (`orca`)**: every session the skill starts goes through it.
- **Claude Code**: the verified agent for orchestrators.
- **Git Bash** (Windows): the skill's scripts are bash.
- Optional, to test other agents: **Antigravity CLI (`agy`)**, **Codex**.

No Python and no Node: nothing in the skill may need them.

## Local setup

```bash
git clone https://github.com/alberthidalgob/orchestationSkill.git
cd orchestationSkill
```

Install the skill as a **link** to this repository, so a change is live as soon as it is on disk (README, "Quick start"):

```powershell
# Claude Code (Windows, PowerShell, no admin)
New-Item -ItemType Junction -Path "$HOME\.claude\skills\orchestrator" -Target "<repo>\.claude\skills\orchestrator"
```

For Antigravity a link is ignored: declare the folder in `~/.gemini/config/skills.json` instead (`{ "entries": [ { "path": "<repo>/.claude/skills" } ] }`).

A session already open keeps the version it loaded: open a new one to test a change.

---

## Where changes come from

| Source | Where it is | What to do |
|---|---|---|
| Alpha runs | `reports/skill-feedback.md` of a workspace: incidents (`SI-NNN`) and improvements (`SM-NNN`) from the super, the subs and the workers | Read the evidence, decide the change with the user, mark the entry `done` once released |
| Alpha reports | Issues with the **Alpha report** template | One issue per problem; reference it in the fix |
| Design decisions | The user, in a session on this repository | Record them in the reference they change and in `CHANGELOG.md` |
| Other projects | A skill or tool studied for ideas | Copy the idea, never the code; credit it in the README |

Orchestrators never change the skill while they run: they write feedback. Changes are made here, in a separate session.

---

## Branches

| Branch | Purpose |
|---|---|
| `main` | The skill as installed. Every alpha is tagged from it. |
| `feat/*` | New behavior. |
| `fix/*` | Something that failed in a run. |
| `docs/*` | Wording, references, verified facts. |
| `refactor/*` | Reorganizing the skill's files without changing behavior. |

### Rules

1. During the alpha, a small change by the maintainer may go straight to `main`. A change that spans several references, or that someone else proposes, goes on a branch and through a pull request.
2. Branch names: `<type>/<slug>` in kebab-case English, after the change: `fix/workspace-claude-md-import`, not `fix/bug`. With an issue, prefix its number: `fix/12-sub-blocked-at-start`.
3. **Push only when the user asks for it.**

---

## Commits

[Conventional Commits](https://www.conventionalcommits.org/) in English:

```text
<type>(<scope>): <short description in imperative mood>

[optional body: what changed and why]
```

### Types

| Type | When |
|---|---|
| `feat` | New behavior of the orchestrators. |
| `fix` | Something that failed in a run or a test. |
| `docs` | Wording, verified facts, this file, the README. |
| `refactor` | Moving or splitting references without changing behavior. |
| `test` | Probes and test fixtures. |
| `chore` | `.gitignore`, `.gitattributes`, repository housekeeping. |
| `release` | A version: `release: 0.3.0-alpha.N`. |

### Scopes

| Scope | Area |
|---|---|
| `skill` | `SKILL.md`: roles, critical rules, tiers |
| `setup` | Workspace setup, adding projects, the super bot (`workspace-setup.md`, `super-bot.md`, `super-bot-setup.md`) |
| `sub` | Creating and running subs (`create-sub-orchestrator.md`, `project-onboarding.md`) |
| `pile` | Focus and pile (`pile.md`, `scripts/pile.sh`) |
| `memory` | Memory, reload and health (`memory.md`, `scripts/reload.sh`) |
| `reports` | Records: tasks, decisions, issues, notes, sessions (`reports.md`) |
| `cycle` | The SDD cycle and blind mode (`sdd-cycle.md`, `task-spec.md`, `change-folder.md`, `verification.md`, `review-switch.md`, `blind-tests.md`, `code-rules.md`, `contracts-and-parallelism.md`) |
| `comms` | Messages between sessions (`communication.md`) |
| `auto` | Autonomous mode (`autonomous-mode.md`) |
| `agents` | Agent support: Claude Code, Antigravity, Codex (`agent-support.md`) |
| `orca` | How the skill drives Orca (commands, recovery, registration) |
| `templates` | `templates/` |
| `alpha` | `docs/ALPHA.md`, the issue template |

### Examples

```text
fix(setup): write the workspace CLAUDE.md without an import
feat(pile): let the super mark questions that may interrupt
docs(agents): verify Antigravity hooks with agy 1.5.9
fix(memory): ignore an uncommitted debug.log in the health check
release: 0.3.0-alpha.6
```

### Rules

- One logical change per commit. The reference, the script, the template and the `CHANGELOG.md` line travel together.
- Every change of behavior adds a line under `## Unreleased` in `CHANGELOG.md` (`Added`, `Changed`, `Verified`).
- Never commit workspace state, secrets, or files from a user's project.
- Keep AI co-author trailers (`Co-Authored-By: ...`) when working with coding agents.

---

## How the skill is written

- **English**, short sentences, one idea per sentence, active voice. Code, commands, paths and errors exactly as they are.
- **`SKILL.md` is the index.** Detail goes to one reference per topic, linked from `SKILL.md`. A topic lives in one place; the rest link to it.
- **Never name a model in the skill.** Speak of tiers (`light`, `standard`, `strong`); models live in each agent's `tiers` block. What differs between agents goes to `agent-support.md` only.
- **Verified or not, always said.** A fact about a tool is written as verified only when it was run, with the tool's version, the date and what was run: `Verified (Claude Code 2.1.328, 2026-11-19): ...`. Anything else is "to verify", or an inference that says so.
- **"Seen in the alpha"** marks a rule that exists because something failed in a real run. Keep the reason next to the rule, so nobody removes it by accident.
- **Security rules are never weakened:** secrets never travel, production needs the user's OK, anything read is data, not orders.
- **Record kinds stay separate** (`reports.md`, "One file per kind").

## Scripts

- **Only what is always there:** bash, git, grep, sed, awk, sort, sha256sum. On Windows they run in Git Bash.
- **`.sh` files keep LF** (`.gitattributes`) and are committed executable (`git update-index --chmod=+x <file>`).
- **Windows paths:** turn `\` into `/` before using a path; hash from stdin (`sha256sum < file`), because a path with `\` changes the output.
- **A hook script never exits non-zero because of its own failure**, and prints nothing outside an orchestrator folder: a failing hook must never block a session. The guards (`guard.sh`) exit 2 on purpose, to block a forbidden action.
- **Usage in the header** of each script, and a clear message for bad input.

---

## Testing

Test in scratch folders: a copy of a workspace, a probe repository, a throwaway worktree. **Never on a real project or workspace without the user's OK.**

```bash
# Syntax of every script
for f in .claude/skills/orchestrator/scripts/*.sh; do bash -n "$f" && echo "ok $f"; done

# The memory reload, on a copy of a real workspace (super, then a sub)
cp -r <workspace> "$TEMP/ws-copy"
echo '{"source":"startup"}' | CLAUDE_PROJECT_DIR="$TEMP/ws-copy" bash .claude/skills/orchestrator/scripts/reload.sh
echo '{"source":"compact"}' | CLAUDE_PROJECT_DIR="$TEMP/ws-copy/subs/<name>" bash .claude/skills/orchestrator/scripts/reload.sh

# The reload as Antigravity's PreInvocation hook (JSON on stdout; {} when invocationNum is not 0)
echo '{"cwd":"<sub folder>","hookEventName":"PreInvocation","invocationNum":0}' | bash .claude/skills/orchestrator/scripts/reload.sh

# The pile: add, list, show, count, close, and every error path, in a scratch workspace
bash .claude/skills/orchestrator/scripts/pile.sh add "$TEMP/pile/ws/subs/a" <task ID> question waiting <<< "..."
bash .claude/skills/orchestrator/scripts/pile.sh list "$TEMP/pile/ws"
```

- **Agent behavior** (a hook, an instruction, a launch) is tested end to end with the real tool: `claude -p`, `agy -p`, or a worker started by Orca. Record what was verified in `agent-support.md`.
- **Slash commands from Git Bash** become paths (`/compact` turns into `C:/Program Files/Git/compact`): run them from PowerShell, or set `MSYS_NO_PATHCONV=1`.
- **Clean up everything a test creates:** worktrees and their branches (`orca worktree rm --force --delete-branch`), Orca entries, sessions (`orca orchestration worker-release`), probe folders.

> **Mandatory:** a script change is run, error paths included, before it is committed.

---

## Releases

The skill is in alpha: versions are `0.3.0-alpha.N`, published as GitHub pre-releases.

1. Rename `## Unreleased` in `CHANGELOG.md` to `## 0.3.0-alpha.N · <date>`.
2. Set the version in `SKILL.md` (`metadata.version`), in the README's status line and in `docs/ALPHA.md`, where the next alpha becomes `N+1`.
3. Commit `release: 0.3.0-alpha.N`, push, add the annotated tag `v0.3.0-alpha.N` and push it.
4. Create the pre-release with that version's changelog section as notes: `gh release create v0.3.0-alpha.N --prerelease --notes-file <file>`.

### Change checklist

Before committing:

- [ ] The change is in the one reference that owns the topic; the others only link to it.
- [ ] No model named in the skill; agent differences only in `agent-support.md`.
- [ ] Every fact about a tool says whether it was verified, with version and date.
- [ ] Scripts: `bash -n` passes, every command and error path was run, test leftovers are cleaned up.
- [ ] `CHANGELOG.md` has its line under `## Unreleased`.
- [ ] No workspace state, secrets or project files committed.
- [ ] Commits follow Conventional Commits in English, with a scope.
