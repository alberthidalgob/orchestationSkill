# Alpha testing guide

Version `0.3.0-alpha.6`: less context per session (the skill split by role, records that close finished sessions, a compact Antigravity reload, automatic compaction for workers), every start through a usage check, Codex support, and the sub skeleton in one call (`CHANGELOG.md`). This alpha is for running it on real projects, finding what breaks, and fixing it.

## Before you start

1. **Install the skill** for Claude Code (README, "Usage", step 1).
2. **Clean up old probes in Orca:** remove any test folders left registered in the Orca app (*Remove project*).
3. **Pick a small project** of yours for the first runs: few files, fast tests, nothing that touches production.

## What is in the alpha

| Area | State |
|------|-------|
| Workspace setup, super and subs, star communication | Ready to test |
| Focus and pile (`scripts/pile.sh`), questions that interrupt or not | Ready to test |
| Memory in files, lock, local git per orchestrator | Ready to test |
| SDD cycle with blind mode `instructed` (branches, audit, verify sessions) | Ready to test |
| Contract tests between projects | Ready to test |
| Autonomous mode on prime branches | Ready to test, after the cycle works |
| Agents other than Claude Code as orchestrators | Not verified |
| Blind mode `enforced`, plugins with hooks | Not in the alpha |

## Test plan

Run these in order. Each one builds on the previous. After each, write what happened in an issue (see below), even if it worked.

| # | Scenario | What to check |
|---|----------|---------------|
| 1 | "Set up the orchestrator" | Path questions and checks, languages, files created, local git, Orca registration, the super starts as an Orca bot (or a terminal) |
| 2 | Add a project | Registered in Orca as git; the skill checks where Orca creates worktrees; no setup script is asked for |
| 3 | Restart the super, and open a second super session | The lock: the first is recognized as its own, the second refuses to act |
| 4 | A one-project task, blind mode `off` | Sub started as an independent session (`launch.sh --independent`, no `--keep-open`), onboarding, `PROJECT-MAP.md`, plan with tiers; each worktree created, memory turned off and checked, worker started in it, then cleaned up |
| 5 | The same with blind mode `instructed` | Branches per side, audit of each blind session, verify session, failure reports in terms of the documentation |
| 6 | Two tasks at once, on two projects | Only the focus sub talks directly; the other leaves items in its outbox; the super takes them in order (answers first, then `waiting`), closes them, and asks a question with `interrupt: no` |
| 7 | A task across two projects with a contract | Contracts map with revision, contract tests on both sides, stub for the consumer |
| 8 | Autonomous mode on the task of scenario 4 | Primes created and pushed, PRs into primes, end of mode, per-pair decision, cleanup |
| 9 | Compact or restart sessions in the middle of 4 to 7 | Memory reload: nothing lost, the thread kept |

## How to report

Open an issue in this repository with the **Alpha report** template. One issue per problem. Include:
- the scenario number and the step,
- what you expected and what happened,
- the orchestrator's files involved (`state/`, `reports/`, `memory/`), copied without secrets,
- for Orca problems, the exact command and its answer.

Each fix goes in a new alpha (`0.3.0-alpha.6`...) with its entry in `CHANGELOG.md`.

## Known limits of the alpha

- Blind mode `instructed` relies on instructions and an audit afterwards; the other side can be on disk.
- Hooks exist for Claude Code, Codex and Antigravity: Claude Code (`templates/claude-settings.json`) reloads the memory at `SessionStart`, saves state at `PreCompact`, guards `cd` and the records with `guard.sh` at `PreToolUse`, and draws the status line; Codex (`templates/codex-hooks.json`) runs the same reload, precompact and guard through `codex-hook.sh`; Antigravity (`templates/agy-hooks.json`) only reloads, at `PreInvocation`. The lock, the Antigravity guards and every agent without hooks rely on the agent following the rules.
- Turning off the memory in each worktree is a step the sub follows, not something enforced: the audit of blind sessions is the check.
- If a project still has the setup script of an earlier alpha in Orca, remove it in the Orca app and set agent startup back to start immediately.
- Orca entries for folders can only be removed in the Orca app.

## Logs

Everything that happens is kept, in these places:

| What | Where |
|------|-------|
| Every conversation, whole (messages, tools, outputs) | Claude Code: `~/.claude/projects/<folder>/<session>.jsonl`, also with the automatic memory off |
| Messages between sessions | `orca orchestration inbox` |
| Full-text search over every agent session | `orca search "<text>"` |
| Which sessions took part in each task, and where their transcripts are | `reports/sessions-log.md` of each orchestrator |
| Every Orca command and its answer | `reports/debug.log` of each orchestrator (debug mode: set `"debug": true` in the super's `.orchestrator.json` first, it is off by default) |
| Decisions, tasks, issues, notes, memory | `reports/`, `state/`, `memory/` of each orchestrator |
| Problems of the skill itself | `reports/skill-feedback.md` of the super |
| Every change to those files | the local git history of each orchestrator folder |

**Keep the transcripts for the whole alpha.** Claude Code deletes transcripts older than `cleanupPeriodDays` (30 days by default). Raise it in `~/.claude/settings.json`, for example `"cleanupPeriodDays": 365`, before you start.

**To report an issue,** ask the super: "prepare an alpha report for <what happened>". It gathers the relevant lines of `debug.log`, `sessions-log.md`, decisions and issues, without secrets, in the format of the issue template.
