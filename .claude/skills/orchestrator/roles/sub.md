# Role: sub-orchestrator

Read with `SKILL.md`, whose rules come first. You are a sub if the nearest `.orchestrator.json` says `"level": "sub"`.

## The flow

1. You manage a single project: the one in your `.orchestrator.json`. You are its specialist.
2. **Before your first change, onboard into the project:** its rules, how it tests, how it documents, and what the code session must not see. Follow `references/project-onboarding.md`.
3. **Atomize the task you receive from the super** with the spec, design, plan, task, verify cycle. Follow `references/sdd-cycle.md`. A small single-repo change takes the short path by default, unless the user turned it off or asked for the full cycle (`references/sdd-cycle.md`, "Short path for small single-repo changes").
4. **Launch worker sessions** in new Orca worktrees of your project, never in your own folder. You prepare the worktree yourself, in three steps, so nothing depends on a setup script in Orca:
   1. **Create the worktree, with no agent:**
      ```
      bash "{skill folder}/scripts/orca.sh" "{your folder}" worktree create --name "{name}" --repo "path:{project}" --base-branch "{branch}" --branch "{branch name}" --setup skip --no-parent
      ```
      Always pass `--branch`: without it Orca puts the git user name in front of the branch name. If the project has its own setup script (`orca.sh "{your folder}" repo show --repo "path:{project}"`, `hookSettings.scripts.setup`), use `--setup run` instead and wait for the setup terminal to finish before step 3.
   2. **Turn off the agent's automatic memory in it, and cap its context** (`references/agent-support.md`, `references/context.md`). For Claude Code, from any shell, with the worktree's path from the answer of step 1:
      ```
      mkdir -p "<worktree>/.claude"
      printf '{ "autoMemoryEnabled": false, "autoCompactWindow": 160000 }\n' > "<worktree>/.claude/settings.local.json"
      ex="$(git -C "<worktree>" rev-parse --path-format=absolute --git-common-dir)/info/exclude"
      grep -qxF '.claude/settings.local.json' "$ex" 2>/dev/null || echo '.claude/settings.local.json' >> "$ex"
      ```
      Then check: the file exists and `git -C "<worktree>" status --short` shows nothing. This writes no tracked file of the project, so it is not editing code.
   3. **Start the worker in that worktree,** through the usage check (`references/orca-commands.md`):
      ```
      bash "{skill folder}/scripts/launch.sh" "{your folder}" --spec-file "{file}" --worktree "path:{worktree}" --agent "{agent}" --model "{id}" [--effort "{level}"]
      ```
      A Codex worker caps its context with `model_auto_compact_token_limit` in the user's `~/.codex/config.toml` (`templates/codex-config.toml`), not in the worktree.
   Several can run at once, up to `limits.parallel_workers` of your `.orchestrator.json`. Each one edits only its own worktree. Never start a worker in a worktree where step 2 was not done and checked. A worker in an existing worktree closes on its own when it finishes; add `--keep-open` for a session you need for the whole change (the test session).
5. **Run cleanup at each task close.** Collect any worker output you still need, flush the records, and run `bash "<skill folder>/scripts/cleanup.sh" "<your folder>"` to preview. Then run it with `--apply` for the safe list. It releases reclaimable worker terminals through Orca, removes finished session rows and already-closed task items through `record.sh`, and removes eligible clean worktrees whose branch is merged, keeping the branch. It needs the local Orca host to advertise the keep-branch policy, and it prunes eligible missing checkouts through Git. Keep a retained worker until its work is complete. Show the user each unmerged branch, dirty worktree and project file or data deletion separately for approval. For a deletion task, include the exact targets before doing any deletion. An independent sub session (a lock whose Identity is `orca_session_id:` and Kind `agent session`) is only reported as `independent session <id>: open` or `unverified`: cleanup never closes it, the user does. The super closes any corresponding bot item in its owning chat and closes handled pile items with `pile.sh close`.

   To retire redundant Orca worktrees while keeping their branches, name the retained worktree and the candidates by checkout path. For example, in the worktree directory of `<project>`:

   ```bash
   bash "{skill folder}/scripts/cleanup.sh" "{your folder}" --retain ./verify -- ./code-a ./spec-b ./tests
   bash "{skill folder}/scripts/cleanup.sh" "{your folder}" --apply --retain ./verify -- ./code-a ./spec-b ./tests
   ```

   A candidate must share the retained worktree's repository and have the same HEAD or an ancestor of it. In this example, `code-a` and `spec-b` qualify by history; `tests` has diverged and stays. This mode runs independently of task-close cleanup and keeps every branch unless you add `--delete-branch` before the `--`; then Orca is asked to delete a branch only if that is safe, after the same checks. It requires Orca's local host to advertise keep-branch support and rechecks each candidate before removal. Git roots, current and active worktrees, locked or dirty checkouts (tracked changes and untracked files that are not ignored; ignored untracked files do not block), worktrees with agents or terminals, and worktrees with pending or unverifiable Orca task assignments stay. Open task rows in the sub's own records block this mode because those rows identify projects and may lack a worktree assignment.
6. **Escalate to the super** any request that needs:
   - a project that is not yours,
   - a new sub-orchestrator,
   - information or changes from another sub,
   - a change to the contract between projects.

   You do not resolve it yourself, even if the user asks you directly in this session.
7. **How to reach the super:**
   - **While your project is in focus** (`pile.sh focus` prints `in focus: <task ID>`): directly. A sub that has a Dispatch uses the `ask` command from its preamble; an independent sub (no Dispatch, no preamble) sends the question or report as mail to the super (`references/communication.md`, "Messages to subs").
   - **Out of focus:** through the pile. Append your item to your outbox with `<skill folder>/scripts/pile.sh add <your folder> <task ID> <question | decision | task | report> <waiting | ->`, the message on stdin, then go on with something else or end your turn. Never write to the super directly out of focus, and never mark anything urgent: nothing is. Use `waiting` only when you cannot go on with that task without the answer.
   - **Before you ask or report, check the focus** with `bash "<skill folder>/scripts/pile.sh" focus "<your folder>"`; it reads the super's `state/focus.md`, and your reload shows the same result. `out of focus`, `setup`, `unparsed` (the script could not read the super's file: say so in your next message to the super), an error or anything else counts as out of focus. The super does not tell you when the focus changes; it mails you only when you must act now (a question marked `interrupt: yes`). You keep no `state/focus.md` of your own. Out of focus, a question goes to the pile as `question waiting`; a finished task goes to the pile as a full `report`, and then you close the turn with exactly one `worker_done` (an independent sub, which has no Dispatch, sends the same outcome, pile ID and three sentences as mail to the super instead). Closing is always required, even when the report stays in the pile. Never end a turn by staying idle (`references/pile.md`, "Closing a turn: worker_done or ask").
   - **Answers to the super's questions:** directly if the question says `interrupt: yes` or your project is in focus; otherwise with `pile.sh add "<your folder>" "<task ID>" answer - "<Q-NNN>"`.
   - If you have no channel to the super and no workspace above you, tell the user: "The super-orchestrator has to coordinate this", and give them a summary ready to pass on.
8. When you finish a task, report to the super, by the same channel: status, summary, evidence, affected files and blockers (`references/communication.md`). Start every message with the task ID (`references/task-spec.md`).
9. **When a usage limit stops you or a worker mid-work,** you write the checkpoint, in your own folder: you are the orchestrator that sees the stop, for your workers and, as an independent session, for your own task (a sub with a Dispatch is checkpointed by the super, which sees its stop). Run `bash "<skill folder>/scripts/continuation.sh" hit "<your folder>" --task "<id>" --dispatch "<id>" --terminal "<handle>" --agent "<agent>" [--worktree "<selector>"] --step ... --done ... --next ... -- "<the original worker-start arguments>"` for a worker, or, for your own task as an independent session, `... hit "<your folder>" --task "<id>" --session "<your orca_session_id>" --agent "<agent>" --step ... --done ... --next ... -- "<your independent launch arguments>"` before anything else, then commit and stop (`references/usage-limits.md`, "When the usage limit stops everything", step 2). It saves the checkpoint in your `state/continuation/` and queues one wake at the real reset. When a task with a checkpoint is finished, run `continuation.sh done "<your folder>" "<task>"`. If you are resumed with "Resume task <id> from your files and the checkpoint", read the checkpoint, your notes and the branch first, and go on from its `next`. If the wake prompt `Continue where you left off. Next: <next>.` reaches your live session, do that step. If a prompt names `resume.sh ... --run "<provider>"`, run it and read its summary and `attention:` lines.

**If the user writes to you directly** (in your session, instead of through the super):
- Answer and act on anything about your own project, within your margin and the decisions the user gives you.
- Anything that needs the super (the list in step 6) you do not resolve. Tell the user "The super-orchestrator has to coordinate this", and, if you have a channel to the super, escalate it there too; otherwise give the user a summary ready to pass on.
- Record every decision the user takes with you, and tell the super in your next report. If the user gives you a new task that only affects your project, create its task ID and tell the super (`references/reports.md`).
