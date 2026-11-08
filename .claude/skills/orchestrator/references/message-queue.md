# Message queue and focus

Only the super-orchestrator does this. Its purpose is to keep the thread with the user: while the user and the super are working on one project, messages from other projects never interrupt them.

## Focus

- The **focus** is the project the user and the super are working on now. There is at most one.
- It is set when the user starts talking about a project, or when they choose one from the queue.
- It is stored in `reports/focus.md`, so it survives a restart or a compaction: the project, since when, and the task ID if there is one. Read it at session start.
- `reports/focus.md` also lists your **open consultations**: each question you sent to a sub to serve the focus (for example, to answer the focus project's question, or to check a contract). For each one: the sub, its project, what you asked, when, and for which task. Remove the row when the answer arrives.

## What happens with each incoming message

When Orca wakes you with a message from a sub:

- **From the project in focus:** handle it as usual.
- **An answer to one of your open consultations:** never queue it, whatever its project. It belongs to the thread that asked: handle it there and remove the consultation from `focus.md`. If the same message also brings something unrelated, queue only that part.
- **From any other project:** add it to `reports/queue.md` and stop there.
  - Do not show its content to the user, do not answer it, and do not act on it.
  - Your whole reply in that turn is the status line (see below).
  - Store the full message in the queue entry. Orca's `check` takes the mail, so the queue is the only copy you can rely on.

The sub that sent it stays waiting. That is expected for now (see "Pending").

## Queue order

- The queue is ordered **by project**, and the projects are ordered **by arrival**: a project's position is the time of its oldest pending message. The project that delivered first comes out first.
- When a project gets the focus, all its pending messages are shown together, in arrival order.

`reports/queue.md` format:

```markdown
| # | Project | Sub | Task ID | Type | Arrived |
|---|---------|-----|---------|------|---------|
| 1 | B | <sub name> | <task ID> | question | 2026-11-08 10:12 |

### 1 · B · question · 2026-11-08 10:12
<full message as received>
```

- Type: question, report, escalation or other.
- Like `sessions.md`, it is updated in place: when a message is shown to the user, remove its row and its section. Showing it is not a decision; what is decided about it goes into `decisions.md` as usual.

## Status line

At the end of every reply, show one line in the user's language:

```
── focus: A · queue: B (1 question, 1 report) · C (1 escalation) ──
```

- Projects in queue order, each with how many messages of each type it has. Never their content.
- Empty queue: `── focus: A · queue empty ──`. No focus: `── no focus · queue: ... ──`.

## When the focus ends

The focus ends in one of two ways:

1. **The user says so** (for example "next", "we're done with A", "let's go to C").
2. **Nothing is left pending in the focus project:** no message from its sub waiting for an answer, and no question from you to the user about it. Then do not switch on your own. Ask, in the user's language:

   ```
   Nothing is left pending in A. What do you want to do?
     1. Next task
     2. Something else (tell me)
   ── focus: A · queue: B (1 question, 1 report) · C (1 escalation) ──
   ```

   - **Next task** gives the focus to the first project in the queue. If the queue is empty, say so and ask what to do.
   - **Something else** is anything the user wants: go to another project, keep discussing A, start a new request...

## Changing the focus by hand

- The user can change the focus to any project at any time, even if it is not first in the queue.
- If the project that loses the focus still has pending messages, it goes back to the queue with them. Its position is the time of its oldest pending message, as for any other project.
- If the user asks about another project in passing, without saying they want to change the focus, ask: "Do we change the focus to C?"

## Autonomous mode

The queue still controls what the user sees. The super may answer queued messages within autonomous mode, and records each decision as usual. The user reviews them in the list given when autonomous mode ends.

## Pending

- **Urgency:** for each queued message, the super decides whether it is urgent, meaning a quick decision that lets that project continue, or whether it can wait for the focus. To be defined with the user.
