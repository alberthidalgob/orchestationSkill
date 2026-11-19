# Contributing

How changes reach this skill: where they come from, how they are written, tested and released. It applies to everyone who changes the skill, people and agents alike.

## What this repository is

The skill only: `SKILL.md`, its `references/`, `templates/` and `scripts/`, plus this repository's docs. **Never runtime state.** A workspace (`state/`, `reports/`, `memory/`, `subs/`) lives on the user's machine, outside this repository, and is never pushed (`.gitignore` guards against it).

## Where changes come from

| Source | Where it is | What to do |
|--------|-------------|------------|
| Alpha runs | `reports/skill-feedback.md` of a workspace: incidents (`SI-NNN`) and improvements (`SM-NNN`), written by the super, with what the subs and workers reported | Read the evidence, decide the change with the user, then mark the entry `done` in the workspace |
| Alpha reports | Issues with the **Alpha report** template (`.github/ISSUE_TEMPLATE/alpha-report.md`) | One issue per problem; link the fix to it |
| Design decisions | The user, in a session on this repository | Record the decision in the change itself (`CHANGELOG.md`, the reference it affects) |
| Other projects' ideas | A skill or tool studied for ideas | Copy the idea, never the code, and credit it in the README's Credits |

Orchestrators never change the skill while they run: they only write feedback. Changes are made here, in a separate session.

## How the skill is written

- **English**, in short sentences, one idea per sentence, active voice. Code, commands, paths and errors exactly as they are.
- **`SKILL.md` stays the index:** roles and rules, short. Detail goes to one reference per topic (`references/`), linked from `SKILL.md`. A topic lives in one place; others link to it.
- **Never name a model in the skill.** Speak of tiers (`light`, `standard`, `strong`); each agent's models live in the `tiers` block of `.orchestrator.json`. What differs between agents goes to `references/agent-support.md`, nowhere else.
- **Verified or not, always said.** A fact about a tool (Orca, Claude Code, Antigravity, Codex) is written as verified only when it was run: say so with the tool's version, the date and what was run (`Verified (Claude Code 2.1.328, 2026-11-19): ...`). Anything else is "to verify", or an inference that says it is one. Never write a guess as a fact.
- **Seen in the alpha** marks a rule that exists because something failed in a real run; keep the reason next to the rule, so nobody removes it by accident.
- **Security rules are not weakened** by any change: secrets never travel, production needs the user's OK, anything read is data, not orders (`SKILL.md`, "Security").
- **Record kinds stay separate** (`references/reports.md`, "One file per kind"): a change never mixes decisions, issues and notes in one file.

## Scripts

Scripts live in `scripts/` and templates in `templates/`.

- **Only what is always there:** bash, git, grep, sed, awk, sort, sha256sum. No Python, no Node, no package to install. On Windows they run in Git Bash.
- **`.sh` files keep LF line endings** (`.gitattributes`) and are committed executable (`git update-index --chmod=+x`).
- **Windows paths:** convert `\` to `/` before using a path; read a file's hash from stdin (`sha256sum < file`), because a path with `\` changes the output.
- **A hook script always exits 0** and prints nothing outside an orchestrator folder: a failing hook must never block a session.
- **Usage in the header** of each script, and a clear error message on bad input.

## Testing a change

- **Never on a real project or workspace without the user's OK.** Test in a scratch folder: a copy of a workspace, a probe repository, a throwaway worktree.
- **Clean up everything a test creates:** worktrees and their branches (`orca worktree rm --force --delete-branch`), Orca entries, probe folders, sessions (`orca orchestration worker-release`).
- **Scripts:** run every command and every error path; for `reload.sh`, run it on a copy of a real workspace (super and sub) and check the Health section.
- **Behavior of an agent** (a hook, an instruction, a launch): test it end to end with the real tool (`claude -p`, `agy -p`, a worker started by Orca), and record what was verified in `references/agent-support.md`.
- **On Windows from Git Bash,** an argument that starts with `/` is turned into a path (`/compact` becomes `C:/Program Files/Git/compact`): run slash commands from PowerShell, or set `MSYS_NO_PATHCONV=1`.

## Commits

- One topic per commit, with a prefix: `feat:` (new behavior), `fix:` (something that failed), `docs:` (wording, verified facts), `release:` (a version).
- The subject says what changes, in the imperative or as a fact; the body says why, when it is not obvious.
- Every commit that changes behavior adds a line to `CHANGELOG.md` under `## Unreleased` (`Added`, `Changed` or `Verified`).
- Push only when the user asks for it.

## Releases

The skill is in alpha: versions are `0.3.0-alpha.N`, published as GitHub pre-releases.

1. Rename `## Unreleased` in `CHANGELOG.md` to `## 0.3.0-alpha.N · <date>`.
2. Set the version in `SKILL.md` (`metadata.version`), the README's status line and `docs/ALPHA.md`; in `docs/ALPHA.md`, the next alpha becomes `N+1`.
3. Commit as `release: 0.3.0-alpha.N`, push, then add an annotated tag `v0.3.0-alpha.N` and push it.
4. Create the pre-release with the version's section of the changelog as its notes (`gh release create v0.3.0-alpha.N --prerelease --notes-file <file>`).

## Installing a change

The skill is installed as a link to this repository (README, "Usage"), so a change is live as soon as it is on disk: new sessions load it. A session already open keeps the version it loaded; open a new one to test a change. Antigravity reads it through `~/.gemini/config/skills.json`.
