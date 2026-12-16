# Focus and pile

How the super keeps the thread with the user while several subs work at once. Two channels:

- **The focus project talks directly.** The sub of the project in focus and the super talk through Orca, as usual.
- **Everything else goes to the pile.** The other subs never write to the super: they leave their items in the pile, and the super takes them when it is free. Nothing a sub has to say interrupts the super.

Nothing a sub sends is urgent. A sub that cannot go on marks its item `waiting` and works on something else of its task meanwhile. When it has nothing else to do, it ends its turn the way "Closing a turn: worker_done or ask" says, never by staying idle.

```
user ⇄ super ──── takes the next item ────► pile (pile.sh list)
          │  ▲                                ▲
  asks,   │  │ direct, only the focus         │ appends (pile.sh add)
  sends   ▼  │ project, or "interrupt me"     │
         sub ─────────────────────────────────┘
          ⇅  the sub and its workers talk to each other without the super
       workers
```

## Focus

- The **focus** is the task the user and the super are working on now, identified by its task ID. There is at most one. A task can involve several projects: each of them is in focus for that task.
- If the user is talking about a project before any task exists for it, the focus is that project, with no task.
- **Setup:** while the user and the super work on the workspace itself (configuration, new projects or subs, the skill's feedback), the focus is `setup`: no sub is in focus, and every sub uses the pile. Set it with `pile.sh set-focus "<workspace>" setup`. It starts when the user starts configuring or asks for it, and ends when the user goes back to a task; then offer to take the pile.
- On each owner message, compare the project under discussion with the saved focus. Set the new focus before doing anything else. Also set it when the owner picks an item of the pile, and clear it (`set-focus ... clear`) when it ends with nothing next.
- It is stored in `state/focus.md`, so it survives a restart or a compaction: the task ID and its projects (or the project), and since when. Read it at session start.
- **Set it only with `pile.sh set-focus`,** never by hand: the script writes the focus in `state/focus.md` in the one format that `pile.sh focus` and the status line read.

  ```bash
  bash "<skill folder>/scripts/pile.sh" set-focus "<workspace>" task "<task ID>" "<project>" ["<project>"...]
  bash "<skill folder>/scripts/pile.sh" set-focus "<workspace>" project "<project>"
  bash "<skill folder>/scripts/pile.sh" set-focus "<workspace>" setup
  bash "<skill folder>/scripts/pile.sh" set-focus "<workspace>" clear
  ```

  One example of each: `set-focus "<workspace>" task 2026-11-26-login-sso A B`, `set-focus "<workspace>" project A`, `set-focus "<workspace>" setup`, `set-focus "<workspace>" clear`. The focus is only one of these four forms: free text goes in the task's spec, not the focus.

  `task` puts a task and its projects in focus, `project` a project with no task yet, `setup` the workspace itself, and `clear` leaves no focus. Project names compare case-insensitively, in `set-focus` and in `focus`. The open questions to the subs (below, "The super asks the subs at any time") are listed in the same file, under the focus. The script writes one line, `- Task: <task ID> · projects: <a>, <b> · since YYYY-MM-DD HH:MM`, `- Project: <name> · since ...` or `- Setup: since ...`, in place of the old focus line; `clear` removes only that line and keeps the open questions. `pile.sh root "<folder>"` prints the nearest orchestrator folder at or above a folder.
- **The subs read it; the super does not mail them.** A focus change sends no message. Before it asks or reports, a sub runs `bash "<skill folder>/scripts/pile.sh" focus "<its folder>"`, which reads the super's `state/focus.md` and prints `in focus: <task ID>`, `in focus: <project> (no task)`, `out of focus`, `setup`, or `unparsed` when it cannot read the file (a focus written by hand, or a format it does not know: tell the super); the sub's reload shows the same result at session start. A sub keeps no `state/focus.md` of its own. The super still mails a sub that must act now: a question marked `interrupt: yes` (below, "The super asks the subs at any time").

## The pile

The pile is the open items of every sub, kept in files. Each sub appends to its own **outbox**, `<sub folder>/reports/outbox.md`. The super records closures in its `reports/pile-log.md`. Both files are append-only.

`scripts/pile.sh` does all of it, with only bash, grep, sed and awk. It lives in the skill's folder, not in the workspace or the sub: run it as `bash "<skill folder>/scripts/pile.sh"` (for Claude Code, usually `~/.claude/skills/orchestrator/scripts/pile.sh`), and write that full path in every specification:

| Who | Command | What it does |
|-----|---------|--------------|
| sub | `pile.sh add "<sub folder>" "<task ID>" "<type>" "<flag>" [Q-NNN]`, with the message on stdin | Appends an item to its outbox and prints its ID (`P-<sub>-NNN`) |
| sub | `pile.sh focus "<sub folder>"` | Reads the super's `state/focus.md` and prints `in focus: <task ID>`, `in focus: <project> (no task)`, `out of focus`, `setup` or `unparsed` for this sub |
| super | `pile.sh set-focus "<workspace>" task "<task ID>" "<project>"...` \| `project "<project>"` \| `setup` \| `clear` | Writes the focus in `state/focus.md`, the only way to change it (above, "Focus") |
| super | `pile.sh list "<workspace>"` | Open items of every sub, in the order to take them |
| super | `pile.sh show "<workspace>" "<item ID>"` | One item with its whole message |
| super | `pile.sh count "<workspace>"` | Open items per type, for the status line |
| super | `pile.sh close "<workspace>" "<outcome>" "<item ID>"...` | Closes items: one line each in `reports/pile-log.md` |

An item in the outbox:

```markdown
### P-alpha-014 · 2026-11-20 10:32 · 2026-11-20-alpha-cache · question · waiting
<the sub's message, as it wrote it>
```

**Types:**

| Type | What | Asks the super for |
|------|------|--------------------|
| `answer` | The answer to a question of the super that did not ask to interrupt (below). Carries the question's ID: `· Q-007` | Nothing: it is what the super asked for |
| `question` | Something the sub cannot settle itself (`roles/sub.md`, step 6) | An answer |
| `decision` | A choice for the user | A decision |
| `task` | Work the sub proposes: a new task, a split, a follow-up | A yes or no |
| `report` | A task done, progress, a result | Nothing: read and close |

**Flag:** `waiting` when the sub cannot go on with that task until it has the answer; `-` otherwise.

The message follows `communication.md`: reports compact with the status first; questions and decisions in full sentences, with the options and a recommendation. Every item names its task ID; a message about two tasks is two items.

## Closing a turn: worker_done or ask

Orca wakes the super each time any sub ends a turn. A sub out of focus that only "stays idle" also raises "stopped without reporting". So a sub never ends a turn quietly. Before it asks or reports, it runs `pile.sh focus "<its folder>"`. Anything but `in focus: <task ID>` (or `in focus: <project> (no task)`), an error or `unparsed` included, counts as out of focus. An independent sub has no Dispatch, so Orca raises no "stopped without reporting" for it and sends no `worker_done` into the super's Run: it closes the same way by mailing the super a `worker_done`-shaped report (outcome, pile ID, three sentences) or its question (`communication.md`, "Messages to subs"), and it still never ends a turn quietly.

- **In focus:** ask with `orchestration ask` through `orca.sh` (an independent sub mails instead), or report as `communication.md` says.
- **Out of focus, with a question:** `pile.sh add "<your folder>" "<task ID>" question waiting`, then `ask` or wait, as this file says.
- **Out of focus, done:** add the full report to the pile first (`pile.sh add "<your folder>" "<task ID>" report -`). Then send exactly one `worker_done` (an independent sub: the same content as mail to the super) with the outcome, the pile ID and three short sentences. For example: "Task completed. Report queued as P-project-001. No user decision is pending."
- **The closing message is always required** (`worker_done`, or its mail form for an independent sub), even when the report itself stays in the pile.

## The order to take items

`pile.sh list` gives it:

1. `answer`: the super asked for them.
2. `question` and `decision` marked `waiting`: a sub is stopped.
3. The other `question` and `decision`.
4. `task`.
5. `report`.

Within each group, the oldest first. The super can take any item out of order when the user asks for it.

## When the super takes items

- When there is no focus, when the focus ends, or when the user says "next" or asks for the pile.
- **Never in the middle of the focus:** while the user and the super work on the focus, the pile only shows its counts in the status line.
- To handle an item, run `pile.sh show`, then act. A decision goes to the user first. Record it in `decisions.md` as usual.
- Answer through `orca.sh "<workspace>" --pile-item "<item ID>" orchestration send ...`. A successful send closes the item. Add `--keep-open` after the ID to leave it open.
- Recording the task close in the super's folder closes its open pile items. A sub's task close leaves them visible to the super. Use `pile.sh close` for an item handled without an answer.

## Parking a task

The sub stops at a clean point and writes the branch or worktree, what is done and the next step in `reports/tasks/<id>/task.md`. It marks the task `parked` with `record.sh task` and adds a `report` with `pile.sh add` naming the parked task and its resume point. The super shows it as parked with its pile ID and leaves it open. When the owner asks to resume, give the sub the same task ID and resume point. The sub reads the record, marks it in progress and continues. Close the pile item with `pile.sh close` once the sub resumes.

## The super asks the subs at any time

The super can send any sub a task or a question whenever it wants, in or out of focus (`task-spec.md`). Each question gets an ID, `Q-NNN`, and is listed as open in `state/focus.md` (who, what, when, for which task, and whether it interrupts). Remove the question from `focus.md` when its answer is handled. See communication.md, Messages to subs.

## What reaches the super directly

Only these wake the super with content:
- messages from a sub about the focus task (or the focus project, when the focus has no task),
- answers to questions marked `interrupt: yes`.

**Orca still wakes the super** when a sub that has a Dispatch ends a turn, and an independent sub's mail wakes it the same way: that is how Orca works, and it cannot be turned off from the skill. That is why a sub out of focus closes every turn with a `worker_done` or an `ask` ("Closing a turn: worker_done or ask"). When the notice comes from a sub out of focus, the super does not show it, does not act on it and does not read the sub's output: its content is in the pile. It ends its turn with no reply: in Claude Code the status line refreshes by itself; with another agent, only the short status line. A sub that reported directly while out of focus is reminded once to use the pile.

Before routing direct mail, compare its project with the current conversation. If the saved focus let a different project through, ask the sending sub to put the mail in the pile if it has no item yet. Ask the owner to confirm the focus and leave the mail in the pile. An answer marked `interrupt: yes` can reach the chat as agreed. Start any mail you relay with its source, for example `[pixel] the sub asks …`.

## Status line

Claude Code draws `statusLine` under the prompt in a terminal view. When it draws the line, never write it by hand. Orca's chat view has no `statusLine`, for a bot or for a session shown as chat. Keep the bot's setting for terminal views and Orca's rate limits (`super-bot.md`, rule 8). When the user has loaded the `orchestrator-status` plugin, its Orca status bar item and panel show the state in chat. Without the plugin, a Claude bot in chat ends each reply with the short line below.

`scripts/statusline.sh` reads the focus that `pile.sh set-focus` wrote in `state/focus.md`.

```
super │ ● login-sso (A, B) │ pile: 1 answer · 2 questions (1 waiting) │ off: C, D │ ctx 84k
sub A │ ● in focus │ tasks: 2 │ ctx 61k
```

One color per item: the role (red super, orange sub, like their Orca badges), the focus green, the pile cyan (yellow when a sub is waiting), out of focus magenta, the tasks blue, and the session's context grey, yellow past `limits.context.reset` and red past `limits.context.hard` (`context.md`).

**With an agent that has no status line** (Antigravity, Codex, or Claude in chat without the plugin), end every reply with one short line in the user's language, and nothing more (no list of the subs out of focus, no explanations): tasks by the short name of their ID (without the date), their projects in brackets.

```
── login-sso (A, B) · pile: 1 answer · 2 questions (1 waiting) ──
```

Empty pile: `── login-sso (A, B) · pile empty ──`. No focus: `── no focus · pile: ... ──`. Focus on a project with no task: `── A (no task) · ... ──`.

When the pile changes, the super may also run `bash "{skill folder}/scripts/worktree-meta.sh" "{workspace}"`. The user then sees each registered sub's short state as its comment in Orca's worktree list.

## When the focus ends

1. **The user says so** ("next", "we're done with this", "let's go to C").
2. **Nothing is left pending in the focus:** no message about it waiting, from any of its projects, and no question from the super to the user about it. Then do not switch on your own. Ask, in the user's language:

   ```
   Nothing is left pending in login-sso. What do you want to do?
     1. Next item in the pile
     2. Something else (tell me)
   ```

   - **Next item** takes the first item of `pile.sh list`, and its task gets the focus.
   - **Something else** is anything the user wants: another task or project, keep discussing this one, a new request...

The user can change the focus to any task or project at any time. If they name a project with several open tasks, ask which one. If they ask about another task in passing, ask: "Do we change the focus to cache-fix?"

## Autonomous mode

The super takes the pile's items itself, in the same order, decides within autonomous mode and records every decision. The user reviews them in the list given when autonomous mode ends (`autonomous-mode.md`).
