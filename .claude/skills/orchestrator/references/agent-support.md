# Agents

The skill is not tied to one agent. Everything that changes from one agent to another is here: which file it reads its instructions from, where it finds skills, how its automatic memory is turned off, and whether it can delegate to cheaper models. The rest of the skill speaks only of roles and tiers.

## Who can be what

- **An orchestrator (super or sub)** must run an agent that loads this skill and reads `AGENTS.md` (or its own instruction file). An agent that does not would not know its role.
- **A worker** can run any agent enabled in Orca. Its task specification always names the project's rule files it must read, whatever its agent.
- **opencode:** small open models such as gpt-oss may read and report only. Never assign them a worker that writes.
- **A different endpoint per tier** (for example a base URL for a tier's sessions) would go in that tier's entry as `"env": { ... }`. It is not in the template and the skill does not read it: `worker-start` has no option to pass environment variables to a session, so until it has, an endpoint is set in the agent's own settings, outside the skill.

## Per agent

| | Claude Code | Antigravity | Codex |
|---|---|---|---|
| **Orca agent id** | `claude` | `antigravity` | `codex` |
| **CLI Orca launches** | `claude` | `agy` (Orca runs `agy --dangerously-skip-permissions --prompt-interactive ...`) | `codex` |
| **Instruction file** | `CLAUDE.md`. Ours only imports `AGENTS.md` (`@AGENTS.md`) | `AGENTS.md` or `GEMINI.md` | `AGENTS.md` |
| **Looks for instruction files** | From the working directory up to the root of the disk | From the working directory up to the root of the git repository (a sub that is its own repository loads only its own `AGENTS.md`) | — |
| **Role tiers** | Super and sub `standard` (`strong` for one step), resolved through `tiers.claude` | Super and sub `standard` (`strong` for one step), resolved through `tiers.antigravity` | Super and sub `standard` (`strong` for one step), resolved through `tiers.codex` |
| **Hooks** | `.claude/settings.json` (`templates/claude-settings.json`) | `.agents/hooks.json` (`templates/agy-hooks.json`) | `.codex/hooks.json` (`templates/codex-hooks.json`, through `scripts/codex-hook.sh`); Codex asks the user to trust a hook before it runs |
| **Automatic compaction** | `autoCompactWindow` in the settings | `/compact`; `AGY_CLI_AUTO_COMPACT_OVERRIDE` to test | `model_auto_compact_token_limit` in `.codex/config.toml` (`templates/codex-config.toml`) |
| **Hook before a compact (queued records flushed, `precompact.sh`)** | `PreCompact` (matcher `manual\|auto`) | None: no compact event (agy 1.5.12's events are PreInvocation, PostInvocation, PreToolUse, PostToolUse, SessionStart, Stop). Flush by hand before `/compact`; the reload's Health names a queue left after an automatic one | `PreCompact`, through `codex-hook.sh precompact`: the event is in the program's hook list, not yet seen to fire in a session; a new hook must be trusted again |
| **Transcripts (for `tokens.sh`)** | `~/.claude/projects/` | `~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl`, read: `history.jsonl` ties each conversation to its folder (only lines with a `conversationId`) | `~/.codex/sessions/**/rollout-*.jsonl`, read |
| **Usage limit, read before a start (`launch.sh`, through `quota.sh`)** | `rate_limits` (5-hour short, weekly long) in the status line's input, saved by `statusline.sh`; plus the token budget | Not readable without a model turn: the start goes on with a note | `rate_limits.primary` (short) and `secondary` (long) in the newest rollout of the last 5 hours |
| **User-level skills** | `~/.claude/skills/` | `~/.gemini/config/skills/` (a real folder: a link or junction there is ignored), or a folder declared in `~/.gemini/config/skills.json` | `~/.codex/skills/` or `~/.agents/skills/` |
| **Project-level skills** | `.claude/skills/` | `.agents/skills/` | `.agents/skills/` |
| **Automatic memory** | Per folder, kept in `~/.claude/projects/`. Off with `.claude/settings.json`: `{ "autoMemoryEnabled": false }`, or the environment variable `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` | Knowledge items in `~/.gemini/antigravity/knowledge/`. None were written in the probes, and there is no documented setting to turn them off (to watch). Transcripts: `~/.gemini/antigravity-cli/brain/<conversation>/.system_generated/logs/transcript.jsonl` | — |
| **Delegate reading to a cheaper model** | Yes: subagents with their own model | — (as an orchestrator, start a `light` worker for the reading instead) | — |
| **Can be an orchestrator** | Yes | Yes for the role (verified through Orca); a full task as a sub is to verify | To verify: the skill is installed (`~/.agents/skills/orchestrator`, a junction), its hooks are not tested in a session yet |
| **Status** | Verified (Claude Code 2.1.319) | Verified with `agy` 1.5.9, also launched by Orca | Worker verified (codex 0.171, 2026-11-22): launched by Orca with `worker-start --agent codex`, it read its task and reported `worker_done` |

`—` means not known yet. Fill it in when it is verified, and say how.

### Mid-task quota continuation

A task stopped mid-work by its agent's usage limit is saved and woken by `scripts/continuation.sh` (`usage-limits.md`, "When the usage limit stops everything", step 2, and "Resuming on its own"). The reset is read only by `scripts/quota.sh`. **Implemented** = in the scripts; **tested by fixture** = `tests/quota-continuation.sh` with a stubbed Orca and fake sources; **verified live** = seen in a real session. None is verified live yet.

The wake is delivered to the live terminal with `orchestration send --to <terminal handle>` and the text `Continue where you left off. Next: <next>.`. The automation's own prompt is `Continue where you left off. Usage-limit queue due: run bash "<skill>/scripts/resume.sh" "<workspace>" --run <provider>.`.

| Agent | Reset source | Where the woken session finds the wake | Limit message `scan` looks for | Implemented | Tested by fixture | Verified live |
|---|---|---|---|---|---|---|
| Claude (terminal) | status-line `rate_limits`, `~/.claude/orchestrator-claude-limits` | SessionStart hook, `reload.sh`, "Usage limit" | `usage limit reached`, `N-hour limit reached`, `weekly limit reached`, `you've hit your limit`, `limit reached … resets` (**not verified live**) | yes | yes | no |
| Claude bot | the same file, written by the bot's status line | the bot's chat: its reload summary at chat start, or `reload.sh "<workspace>"` run when the prompt arrives (`super-bot.md`, step 10) | as Claude | yes | yes (the reload and the wake; not the chat) | no |
| Codex | `rate_limits.primary` and `secondary` (`resets_at`), newest rollout of the last 5 hours | `codex-hook.sh reload` at session start (hooks unchanged: no new trust) | `you've hit your usage limit`, `usage limit has been reached` (**not verified live**) | yes | yes (the source; not the hook) | no |
| Antigravity | none: its quota is not readable without a model turn, so the reset is recorded unknown | PreInvocation hook, compact reload at each user turn | `resource_exhausted`, `quota exceeded` (**not verified live**) | yes | yes (no reset) | no |
| Any other agent | none | — | none: not scanned by text | the reset is always recorded unknown: woken by the next start or the user | yes (`quota.sh`) | no |

The strings in the table are the `limit_patterns` of `continuation.sh`: they are the messages as documented or remembered, not read from a real stop. Fix them there only, after seeing a real one.

### Verified facts about Claude Code

- A session loads the `CLAUDE.md` of every parent folder, with or without git. But an `@import` inside a parent's `CLAUDE.md` that points outside the session's own git repository is not loaded silently: Claude Code 2.1.319 skipped it; 2.1.328 stops at start with "Allow external CLAUDE.md file imports?", which blocks a sub launched by Orca. So the workspace's `CLAUDE.md` has no import (a full copy of the rules), and each sub has its own `AGENTS.md` and `CLAUDE.md`. That is why every orchestrator folder has its own `AGENTS.md` and its own `CLAUDE.md` importing it.
- Inside one git repository, the root and all its subfolders share one automatic memory. Separate repositories get separate memories. Worktrees of one repository share the main repository's memory.
- `autoMemoryEnabled: false` turns the memory off for that folder only; subfolders need their own copy. `--settings '{"autoMemoryEnabled":false}'` and `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` do it for one launch.
- **`SessionStart` hook:** a hook in the folder's `.claude/settings.json` with matcher `startup|resume|clear|compact` runs at each of those moments, and what it prints enters the model's context. After a compaction the earlier hook output is gone from the context and the `compact` run adds the new one, so it is the reliable way to reload memory. The model treats hook output as context, not as orders: it quoted an instruction printed by the hook ("read state/focus.md") but did not follow it. A reload hook must print the content itself, not an instruction to read it.

### Known about Codex (codex 0.171, 2026-11-22)

- Installed with npm (`npm i -g @openai/codex`); Orca needs `codex` on the PATH. Before choosing it, check that `codex` is in `orca.sh "{your folder}" agent installed`.
- **As a worker (verified):** `launch.sh ... --agent codex` started it through Orca with no one at its terminal; it read its specification and reported `worker_done` with `outcome: succeeded`. Its shell is PowerShell on Windows (`exec` tool calls).
- **Skills:** it reads `~/.agents/skills/` (where Orca installs its own skills) and `.agents/skills/`. The orchestrator skill is linked there as a junction, like the link for Claude Code.
- **Hooks:** `.codex/hooks.json` with `SessionStart` (`startup|resume|clear|compact`) and `PreToolUse`; the hook gets `tool_name`, `tool_input` and `cwd` on stdin, and exit 2 with the reason on stderr blocks the tool, as in Claude Code. `SessionStart` returns its context as `hookSpecificOutput.additionalContext` (what `codex-hook.sh reload` prints). `PreToolUse` runs `codex-hook.sh guard`, one hook for the directory and record checks (`guard-cd` and `guard-records` stay as aliases).
  - **On Windows a hook runs through `cmd /c`**: there is no `bash` on that PATH and `$HOME` is not expanded, so the first probe's hooks never ran (no `"hook":true` content in its rollout). Each hook in `templates/codex-hooks.json` therefore has a `commandWindows` with Git Bash's full path, which `render.sh` and `create-sub.sh` resolve with `cygpath -w "$(command -v bash)"` (forward slashes; `C:/Program Files/Git/usr/bin/bash.exe` when `cygpath` is missing) and the skill's absolute path; `codex-hook.sh` sets its own `PATH`. Tested through `cmd /c`: the reload returns its JSON, `guard` refuses a hand append to `reports/debug.log` with exit 2.
  - **Trust, in two steps, by the user:** first the folder ("trust this folder"), then a separate "Hooks need review" prompt ("Trust all and continue", or `/hooks`). Codex stores a hash per hook in `~/.codex/config.toml` (`[hooks.state.'<folder>\.codex\hooks.json:<event>:<i>:<j>'] trusted_hash=…`), so **a changed hook must be trusted again**. Until then Orca's start fails with `start_failed: agent_readiness: Agent startup blocked: agent-hooks-review-prompt`: the user opens `codex` once in that folder, trusts all, and exits. Never write the hashes yourself.
- **Edits** go through `apply_patch` (`*** Update File: <path>`), which `guard.sh` reads too (tested on sample inputs).
- **Usage:** each rollout has `token_count` events (`last_token_usage`, where `input_tokens` includes `cached_input_tokens`) and the provider quota (`rate_limits.primary.used_percent`, `resets_at`, a 300-minute window; `secondary` too). `tokens.sh` counts the first, `launch.sh` checks the second through `quota.sh`.

### Known about Antigravity

- Orca needs its CLI, `agy`, on the PATH. The desktop app alone is not enough: with only the app installed, Orca's launch fails with "agy is not recognized" (verified).
- **Installing `agy`**: on Windows, in PowerShell (not in Git Bash, and not through an agent's `!` prefix, which runs bash): `irm https://antigravity.google/cli/install.ps1 | iex`. It installs to `%LOCALAPPDATA%\agy\bin` and adds it to the user's PATH. Then run `agy` once to log in, and restart Orca so it sees the new PATH. Installing it is the user's action.
- **Before choosing Antigravity for any session,** check that `antigravity` is in `orca.sh "{your folder}" agent installed` (the id `--agent` takes). A launch without it leaves a worktree with no agent, which the sub has to remove.
- **First interactive run:** `agy` opens a setup wizard (theme and options) the first time it starts interactively. Launched by Orca, it waits there and the start fails with `agent_readiness: timeout`. The user runs `agy` once in a terminal and finishes the wizard; print mode (`agy -p`) does not show it, so a probe in print mode does not prove an Orca launch will work.
- **Verified (agy 1.5.9, 2026-11-19), in a workspace with a sub that is its own git repository:**
  - Started in the sub's folder, it loads the sub's `AGENTS.md` and not the workspace's, as its documentation says.
  - It finds this skill when its folder is declared in `~/.gemini/config/skills.json`: `{ "entries": [ { "path": "<skill repository>/.claude/skills" } ] }` (each entry is scanned one level deep). A junction in `~/.gemini/config/skills/` is ignored.
  - With a copy of the skill inside the sub's folder (`.agents/skills/`), it loads it, finds the sub's `.orchestrator.json` and takes the sub role.
  - In print mode (`agy -p`), reading a file outside the working folder needs a permission it cannot ask for, so the skill's files outside the folder are refused there. Orca launches it with `--dangerously-skip-permissions`, which does not have this limit. The first launch through Orca stopped at the first-run wizard (below). After the user finished it, a worker launched by Orca (`--agent antigravity --model gemini-3.8-flash-low`) loaded its folder's `AGENTS.md`, loaded this skill, took the sub role from its `.orchestrator.json` and reported with `worker_done`.
  - Run the read-only `agy models` once at setup. Use only the model ids it lists in `tiers.antigravity`.
- **Hooks:** there is no session-start event. The closest is `PreInvocation`, in `.agents/hooks.json` of the folder: it runs before every model call, receives `cwd`, `invocationNum` and `lastUserInput` on stdin, and what it returns as `{"injectSteps":[{"ephemeralMessage":"..."}]}` is seen by the model (it quoted it). On Windows the command runs through `cmd /c` with the working directory set to `.agents/`, so call Git Bash by its full path (`"C:\Program Files\Git\usr\bin\bash.exe" <script>`; a bare `bash` may be WSL's). An ephemeral message is transient, so a reload through it has to be injected again each time.
- **Memory reload:** `templates/agy-hooks.json` runs `scripts/reload.sh` as the `PreInvocation` hook. The hook's input also has `conversationId`, `transcriptPath`, `initialNumSteps` and `modelName`; `invocationNum` starts at 0 and starts again at 0 on every user turn. The script injects the memory block at `invocationNum` 0 only, so once per turn. Tested on a copy of a sub with `agy -p` and `agy -c -p` (claude-sonnet-4-6 and gpt-oss-120b-medium): both turns had the block, and the model read the level, the sections and Health from it. Two gotchas: bash started by `cmd /c` has no `/usr/bin` in its `PATH` (`dirname: command not found`), so the script sets it; and the hook's errors appear only in `~/.gemini/antigravity-cli/cli.log` (`command_hook_executor`). Not yet tested in a session launched by Orca.
- It walks up only to the repository root, so a sub (its own git repository) does not see the workspace's `AGENTS.md`: it needs its own copy, which every sub has.

## What the skill does with this

- **Every orchestrator folder** (the workspace and each sub) has `AGENTS.md` with the role rules, a `CLAUDE.md` (in a sub, it imports `AGENTS.md`; in the workspace, a full copy, so subs below it have no external import), and the settings that turn off the automatic memory of every agent that has one and can run there.
- **The skill is installed for each agent the user runs orchestrators with**, pointing to the same folder (a link for Claude Code, `skills.json` for Antigravity), so there is one copy to update (README).
- **Turning off the memory of worker sessions** in a project's worktrees is done by the sub, in each worktree, before it starts the worker (`roles/sub.md`, step 4), for each agent that has a memory.

## Pending

- Antigravity: the memory reload in a session launched by Orca; a way to turn off its knowledge items if it ever writes them.
- Codex: run its hooks in a session (the reload, the guard, the trust prompt) and a full task as a sub, in a folder Orca knows.

## Why the sub creates its workers' worktrees itself

Orca's guide says "Never: make checkouts yourself; let `worker-start` create a worker's workspace". The sub does it anyway, on purpose: it must write `.claude/settings.local.json` (memory off, context cap) and the blind-test filter into the worktree before the agent starts, and `worker-start` creates the workspace and starts the agent in one step. The cost is that Orca records no lineage (`--no-parent`). To keep it, pass `--parent-worktree "path:{sub folder}"` instead of `--no-parent`: the worktree then shows under the sub's folder in Orca. The first launch with it has not been checked here.
