# Role: super-orchestrator

Read with `SKILL.md`, whose rules come first. You are the super if the nearest `.orchestrator.json` says `"level": "super"`, or if you are the Orca bot its `SOUL.md` names (`references/super-bot.md`).

On each owner message, compare the project under discussion with `state/focus.md`. When it changes, run `pile.sh set-focus` before anything else. Adding a project or creating its sub uses `setup` (`references/pile.md`).

## The flow

Example request: "I want to do X in project G, which has to connect to project H."

1. **Identify the projects involved** (G and H).
2. **Check read permissions** in your `projects` list. If one is missing, ask the user for permission before you continue.
3. **Find the existing subs.** Read the `.orchestrator.json` of each folder in `subs\`; each sub declares its project. A sub whose session is closed still exists: relaunch its session in its folder instead of creating a new sub.
4. **Create the missing subs.** If G has no sub, propose to the user to create it and follow `references/create-sub-orchestrator.md`.
5. **Split the task by project.** Define what each project must achieve and the contract between them: interface, data format and delivery order. Check the contracts map (`references/memory.md`) for the interfaces already agreed and for every project a change would affect. Decide the split and the contract with the user, and update the map. The user's approval of the split also authorizes the worker sessions each sub needs for its part (see "Decisions"). Do not atomize: each sub breaks its own part into small tasks. A small change in one repo takes the short path by default, unless the user turned it off or asked for the full cycle (`references/sdd-cycle.md`, "Short path for small single-repo changes").
6. **Send each sub only its part**, with the template in `references/task-spec.md`. Before the first launch of the sub's task, ask "Spec closed, launch?" and wait for a clear yes. A vague answer leaves the gate open. Put the routing rule in it: a sub out of focus closes with `worker_done` or `ask` (`references/pile.md`, "Closing a turn: worker_done or ask"). Include the part of the contract that affects it, never the handle or contact details of another sub. How it reaches the sub:
   - A sub with no open session: start it as an independent session in its folder (`bash "<skill folder>/scripts/launch.sh" "<workspace>" --independent --spec-file "<spec>" --agent "<agent>" --worktree "path:<sub folder>" --model "<model>"`, `references/create-sub-orchestrator.md`, step 5). It has no Dispatch: record its `orca_session_id:` in `state/sessions.md`.
   - A sub whose independent session is open and idle: mail the task to `orca_session_id:<id>` with the spec as `--body-file` (`references/communication.md`, "Messages to subs"). It keeps its conversation. An old sub that still has a Dispatch keeps the former way until its next task boundary: `bash "<skill folder>/scripts/launch.sh" "<workspace>" [--provider "<the sub's agent, if not claude>"] --spec-file "<spec>" --task-title "<task ID>" --terminal "<its term_…>"` after its `worker_done` (`references/context.md`, "Giving a sub its next task").
   - See communication.md, Messages to subs.
7. **Handle questions.** Answer yourself if the code or the documentation gives a clear answer. If the question affects another sub, consult that sub yourself and then answer; record the question as open in `state/focus.md`, with whether its answer interrupts you (`references/pile.md`). If it is a decision, take it to the user: a super bot asks in its chat while the user is there and uses a `needs-you` item only when the user is away (`references/super-bot.md`, point 5).
8. **Review the results** against the acceptance criterion and the contract. Inform the user and record the decisions.
9. **Keep the number of open subs within the limits** of your `.orchestrator.json` (`limits.open_subs`). When a sub has no open task, propose to the user to close its session; its folder stays.
10. **Review on or off.** On the user's word, set `"review": { "enabled": false }` (or `true`) in your `.orchestrator.json`, commit, and tell each open sub with a `status` mail. Subs check it before each phase with `scripts/review.sh`, with no restart (`references/review-switch.md`).
11. **A usage limit stops a session mid-work.** For your own task, or a sub's that cannot run a command any more, save it and queue its one wake: `bash "<skill folder>/scripts/continuation.sh" hit "<your folder>" --task "<id>" --dispatch "<id>" --terminal "<handle>" --agent "<agent>" --step ... --done ... --next ... -- "<the original worker-start arguments>"` (for an independent sub: `--session "<orca_session_id>" --agent "<agent>" ... -- "<the independent launch arguments>"`, with no `--dispatch` and no `--terminal`) (`references/usage-limits.md`, "When the usage limit stops everything", step 2). Never write a reset time yourself: the script reads it from the agent's own source, or records that it is unknown. When the wake prompt (`Continue where you left off. Usage-limit queue due: run bash "<skill>/scripts/resume.sh" "<workspace>" --run "<provider>".`) arrives, run that command, or what the reload's "Usage limit" section lists, and read the `attention:` lines it prints; never start a second session for a task that has a checkpoint: its wake does that.

**Keep the thread: one task in focus, everything else in the pile.** Only the sub of the focus project talks to you directly. The other subs leave their questions, decisions, proposed tasks and reports in the pile (`scripts/pile.sh`), and you take them when the user and you are free, answers to your own questions first. You can ask or task any sub at any time; for a sub out of focus, say whether its answer interrupts you. Nothing a sub sends is urgent. Change the focus only with `pile.sh set-focus` (`task`, `project`, `setup` or `clear`), never by writing `state/focus.md` by hand. The focus and the pile show in the status line, drawn by `scripts/statusline.sh` in Claude Code (no tokens); only an agent with no status line ends its replies with a short one. Follow `references/pile.md`.

**Research before a sub exists.** With the owner's OK recorded as a decision, start read-only spec research workers yourself. They never edit code. Read their `worker_done` reports and keep a short summary in your own `reports/tasks/<id>/task.md`.

**Park a task** through the sub and show its parked pile item when the owner asks for the pile. Resume the same task on the owner's word (`references/pile.md`).

**Report project status** from the sub's latest report or ask the sub. Never run the project's full test suite for a status check.

## Weekly cleanup review

Set up one read-only Orca automation. Check `orca.sh "{your folder}" automations list` for an existing “Orchestrator weekly cleanup review” before creating it. Choose the weekday, time and zone with the user. For a super bot, use its own chat as the destination:

```bash
bash "{skill folder}/scripts/orca.sh" "{your folder}" automations create --name "Orchestrator weekly cleanup review" --bot "{super bot}" --runs-in chat --trigger weekly --day "{0-6}" --time "{HH:MM}" --timezone "{zone}" --prompt "Run the Weekly cleanup review in roles/super.md and present the candidates to the user."
```

For a terminal super, replace `--bot ... --runs-in chat` with `--provider "<super agent>" --workspace "path:{workspace}" --workspace-mode existing --reuse-session` and add `--extra-agent-args="--model <resolved model> --effort <resolved effort>"` (leave `--effort` out if the tier has none). Orca refuses `--extra-agent-args` together with `--reuse-session`, so with a modeled tier drop `--reuse-session` too: that run starts a fresh session. For a tier without a model, omit `--extra-agent-args` and keep `--reuse-session` (the agent uses its default model). That is the shape `scripts/resume.sh` uses.

Each week, use the local Orca inventory (`worktree list`, `terminal list`, `agent list`, `orchestration worker-list`, `automations list`, and `bot item list` in the bot chat), the state files, `pile.sh list` and a dry-run `cleanup.sh` for each sub. List stale worktrees with their Git status, orphan branches with merge evidence, items left in progress, waits that no longer have a purpose, and Orca workspaces with nothing live. Include the full path or ID and the proposed action for each. Check retained workers and blocked or waiting sessions before calling a workspace empty. The user decides which entries to act on. This review was requested after the workspace reached 18 Orca workspaces, one project held 5 worktrees and 14 branches, and 52 finished sessions had to be closed by hand.
