# Message queue and focus

Only the super-orchestrator does this. Its purpose is to keep the thread with the user: while the user and the super are working on one task, messages about other tasks never interrupt them.

## Focus

- The **focus** is the task the user and the super are working on now, identified by its task ID. There is at most one.
- A task can involve several projects. **Every project of the focus task is in focus** for messages about that task.
- If the user is talking about a project before any task exists for it, the focus is that project, with no task. When a task is created, the focus becomes that task.
- The focus is set when the user starts talking about a task or a project, or when they choose one from the queue.
- It is stored in `state/focus.md`, so it survives a restart or a compaction: the task ID and its projects (or the project, if there is no task), and since when. Read it at session start.
- `state/focus.md` also lists your **open consultations**: each question you sent to a sub to serve the focus (for example, to answer a question from the focus task, or to check a contract). For each one: the sub, its project, what you asked, when, and for which task. Remove the row when the answer arrives.

## Every message carries its task ID

Every message a sub sends up starts with the task ID it is about (`task-spec.md`, "How to report"). A message about several tasks is split by task.

If a message has no task ID:
1. Infer it from the content, if only one open task of that project fits.
2. If you cannot, treat it as not in focus: queue it with task `unknown`, and ask the sub for the task ID in your reply when it is shown.

## What happens with each incoming message

When Orca wakes you with a message from a sub:

- **About the focus task:** handle it as usual, whatever the project.
- **From the focus project, when the focus has no task yet:** handle it as usual.
- **An answer to one of your open consultations:** never queue it, whatever its project or task. It belongs to the thread that asked: handle it there and remove the consultation from `focus.md`. If the same message also brings something unrelated, queue only that part.
- **About any other task**, even from a project that is also in the focus task: add it to `state/queue.md` and stop there.
  - Do not show its content to the user, do not answer it, and do not act on it.
  - Your whole reply in that turn is the status line (see below).
  - Store the full message in the queue entry. Orca's `check` takes the mail, so the queue is the only copy you can rely on.

The sub that sent it stays waiting, unless the message is urgent (see "Urgency").

## Queue order

- The queue is ordered **by task**, and the tasks are ordered **by arrival**: a task's position is the time of its oldest pending message. The task whose messages arrived first comes out first.
- When a task gets the focus, all its pending messages are shown together, from every project, in arrival order.

`state/queue.md` format:

```markdown
| # | Task ID | Project | Sub | Type | Arrived |
|---|---------|---------|-----|------|---------|
| 1 | 2026-11-07-cache-fix | C | <sub name> | question | 2026-11-08 10:12 |

### 1 · 2026-11-07-cache-fix · C · question · 2026-11-08 10:12
<full message as received>
```

- Type: question, report, escalation or other.
- Like `sessions.md`, it is updated in place: when a message is shown to the user, remove its row and its section. Showing it is not a decision; what is decided about it goes into `decisions.md` as usual.

## Status line

At the end of every reply, show one line in the user's language. Name tasks by the short name of their ID (without the date), with their projects in brackets:

```
── focus: login-sso (A, B) · queue: cache-fix (C): 1 question · docs-api (A): 1 report ──
```

- Tasks in queue order, each with its projects and how many messages of each type it has. Never their content.
- A project can appear in the focus and in the queue at the same time, for different tasks (A above).
- Empty queue: `── focus: login-sso (A, B) · queue empty ──`. Focus on a project with no task: `── focus: A (no task) · ... ──`. No focus: `── no focus · queue: ... ──`.

## When the focus ends

The focus ends in one of two ways:

1. **The user says so** (for example "next", "we're done with this", "let's go to C").
2. **Nothing is left pending in the focus task:** no message about it waiting for an answer, from any of its projects, and no question from you to the user about it. Then do not switch on your own. Ask, in the user's language:

   ```
   Nothing is left pending in login-sso. What do you want to do?
     1. Next task
     2. Something else (tell me)
   ── focus: login-sso (A, B) · queue: cache-fix (C): 1 question ──
   ```

   - **Next task** gives the focus to the first task in the queue. If the queue is empty, say so and ask what to do.
   - **Something else** is anything the user wants: go to another task or project, keep discussing this one, start a new request...

## Changing the focus by hand

- The user can change the focus to any task or project at any time, even if it is not first in the queue.
- If the user names a project with several open tasks, ask which task.
- If the task that loses the focus still has pending messages, it goes back to the queue with them. Its position is the time of its oldest pending message, as for any other task.
- If the user asks about another task or project in passing, without saying they want to change the focus, ask: "Do we change the focus to cache-fix?"

## Autonomous mode

The queue still controls what the user sees. The super may answer queued messages within autonomous mode, and records each decision as usual. The user reviews them in the list given when autonomous mode ends.

## Urgency

Waiting for the focus is fine for most messages, but not when a sub is blocked by a decision that takes the user a few seconds. For those, the super shows a **decision card** without changing the focus.

**When a queued message is urgent:** all of these hold.
- The sub is blocked: it cannot go on with anything else of its task until it has the answer.
- It needs a decision, not a discussion: a few clear options, one of which the super can recommend.
- Answering does not need the user to look into the other task: the card says all that is needed.

Anything else waits for the focus, as before. Reports, results and open questions are never urgent.

**Decision card.** Add it at the end of your reply, before the status line, in the conversation language. At most one card per reply; if there are more, the oldest goes first and the rest wait for the next reply.

```
⚡ cache-fix (C) is blocked: which format for the cache key?
   1. task ID + file hash (recommended: unique and cheap)
   2. file path only
   3. Look at it later (it stays in the queue)
```

- The user answers with the number, without leaving the focus. Option "Look at it later" always exists, and leaves the message in the queue as a normal one.
- Once answered, reply to the sub with the decision, record it in `decisions.md`, and remove the message from the queue.
- In autonomous mode there are no cards: the super decides and records it.
- The status line marks tasks with a pending card: `queue: cache-fix (C) ⚡ 1 question · ...`.
