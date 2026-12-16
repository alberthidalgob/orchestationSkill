# Communication between sessions

How the sessions write to each other. The rule is set by direction: **what goes down is complete, what comes up is compact.** Adapted from caveman and its cavecrew agents (see Credits in the README); nothing of it is installed.

Why by direction:
- What goes down (a specification, a question to a worker) is the receiver's prompt. Compressing a prompt makes the answer worse (measured by Adobe Research, cited by caveman). So it is never compressed.
- What comes up enters the parent's context whole. Every routine report that is shorter leaves room for the next ones, and the parent keeps the thread longer.

Every message between sessions is written in the files language (`SKILL.md`, critical rule 11).

## Going down: complete

Specifications, follow-up instructions and answers to a worker's question: plain, complete sentences, with the template in `task-spec.md`. Concise is fine; dropping a fact, a condition or a negation is not.

## Messages to subs

The one statement of how the super writes to a sub. Other files point here.

- **A task is mailed, to the sub's session.** An independent sub (no Dispatch) gets its next task by mail to its `orca_session_id:` with `--type dispatch` and the spec as `--body-file` (`roles/super.md`, step 6; `context.md`, "Giving a sub its next task"). That keeps its conversation. An old sub that still has a Dispatch keeps the terminal path until its next task boundary: `launch.sh` with `--terminal`.
- **Never `orchestration send --to dispatch:{id}`**, whatever its `--type` (`handoff` included). Orca starts it as a follow-up in a new session with no context. For a super bot, that session shows as the bot's own worker in its "Open work" panel. An independent sub has no Dispatch to address.
- **Messages are for tasks, answers and questions:** a sub's next task (above), answering its question (`orchestration reply` through `orca.sh` when it came through `ask`, otherwise a mail), or a question to it.
- **The command.** Write the body with your file tools, then:

  ```bash
  bash "{skill folder}/scripts/orca.sh" "{your folder}" orchestration send --to "orca_session_id:{id}" --type question --subject "[{task ID}] {subject}" --body-file "{file}"
  ```

  Use `--body-file`, never a long inline `--body` (`references/orca-commands.md`).
- **Addressing:** by `orca_session_id:{id}`, taken from the sub's session record in `state/sessions.md` (`session.sh alive "<id>"` says whether Orca lists it). When Orca replies with `session_caller_terminal_agent`, `orca.sh` looks up the same pane's terminal handle and retries once. If it cannot find the handle, it returns the original error. After an accepted send, `orca.sh` warns when Orca no longer lists the session: the message waits in its inbox until the sub is relaunched (`launch.sh`). Never by bot name plus `--chat`: that reached an old run instead of the session. (A super bot's own task chats are another case: below, "A super bot's own task chats".)
- **Coming back up.** An independent sub has no Dispatch, so its `worker_done` does not reach the super's Run: it mails its report and its question to the super (its `orca_session_id:` or terminal handle, which the super gives it in its first specification) and waits for mail. The super reads them as ordinary mail. If an expected report has not arrived, the super runs `orchestration check --all` before waiting again or asking. Use `--peek` to read unread mail without marking it handled.
- **Undeliverable mail.** Check both `agent list --worktree "path:<sub folder>"` and `terminal list --worktree "path:<sub folder>"` through `orca.sh` with `--environment local`. A listed terminal agent with no live pane (empty terminal list or `terminal_not_found`) is dead. Run `revive.sh "<your folder>" "<sub folder>"` first. Use `launch.sh --independent --replace-dead` if revival fails and the sub is still dead. Tell the owner what happened.
- After revival, use the new handle in `state/sessions.md`. When you mail a pending terminal through `orca.sh`, it fills in the Orca session ID once the agent reports it.
- **Interrupt flag.** A question to a sub out of focus says whether its answer interrupts the super:
  - `interrupt: yes`: the sub answers directly through Orca, and the super handles the answer when it arrives. Use it for information needed now.
  - `interrupt: no` (the default out of focus): the sub answers with `pile.sh add "{folder}" "{task ID}" answer - Q-NNN`, and the answer waits in the pile (`pile.md`).
  - A question to the focus project always gets its answer directly.
  - A sub out of focus never ends a turn without a `worker_done` or an `ask` (an independent sub, with no Dispatch, mails the same content): the rule is in `pile.md`, "Closing a turn: worker_done or ask".
  - The first line of the body says it: `[{task ID}] Q-NNN · interrupt: yes|no · {question}`.
- **Completeness rule:** what goes down is complete, as in "Going down: complete" above. A question carries every fact the sub needs to answer it without asking back.

## Coming up: compact

Routine reports (progress, a task done, verification results) use a fixed shape. The **first word is the status**:

| Status | Meaning | Then |
|--------|---------|------|
| `done.` | The task is finished and checked | What changed, the evidence, `verified:` |
| `partial.` | Part done, the rest cannot be done in scope | What is done, what is left and why |
| `blocked.` | Cannot go on | `need: <what>` |
| `ambiguous.` | The specification has two readings | `ask: <one question>`, in full sentences |
| `too-big.` | The task should be split | `split: <n one-line tasks>` |
| `needs-confirm.` | The next step is destructive or irreversible | `op: <exact command>`, in full sentences |
| `failed.` | Tried and it did not work | `cause: <what>`, `state: <what is left on disk>` |

Example of a code task:

```
[2026-11-20-rate-cache] done.
src/cache.ts:40-58 — TTL read from config, default 300 s.
src/cache.ts:12 — import added.
verified: re-read OK; build OK.
files: src/cache.ts
```

Rules of the compact voice:
- **Answer first.** No greeting, no "I will now", no recap, no offer of help.
- **Payload verbatim.** Code, commands, paths, test names, numbers with their units and error messages are copied character for character. Error messages: the shortest decisive line.
- **Meaning is never dropped.** Articles can go; `not`, `never`, `no`, `only`, `except` never go. One idea per line.
- **Places as `path:line`.** Findings and changes always carry where they are.
- **Totals at the end** when there is a list: `totals: 3 changed, 1 failing`.
- No abbreviations of your own and no invented language: a reader who is not an agent (the user, the audit) must understand it in one reading.

**Full sentences, never compact,** for:
- questions and escalations to the parent,
- decisions, proposals and anything the user will decide on,
- security warnings, secrets found, production,
- destructive or irreversible actions,
- contract changes between projects,
- anything where a fragment could be read two ways.

After that, the next routine report goes back to compact.

## Claims of absence

`no match`, `no issues`, `not found`, `unchanged`, `all tests pass`: whoever receives one checks it once before relying on it (one targeted search, one look at the diff, or the test output). A wrong absence claim hides a problem; checking it is cheap.

## What is never compact

- **Files:** reports, decisions, issues, notes, memory, specifications, commits. They are read later, without the context of the moment.
- **Messages to the user:** in the conversation language, in normal sentences.
- **The skill's own files.**

## Each role's report

| Role | Shape of its final report |
|------|---------------------------|
| sub → super | status; per project task: what was done, evidence, open items; decisions taken within its margin; questions in full sentences. The whole report goes in `reports/tasks/<id>/closing.md`; the `worker_done` carries the status and at most three sentences in `--body`, and the report's path in `--report-path` (Orca's preamble asks for three sentences). An independent sub has no Dispatch and no `worker_done`: it mails the same status, three sentences and report path to the super |
| spec | status; documents changed as `path`, with the sections; questions in full sentences |
| test | status; test groups written as `path`, with the requirement each covers; never anything about the code |
| code | status; changes as `path:line-range — what`; `verified:`; never anything about tests |
| verify | status; `totals: N pass, N fail`; each failure as `requirement · scenario · test path:line · error line` |
| integration | status; branch and commit; conflicts as `path`; `totals` of the test run |
| review | status; `totals: N blocker, N major, N minor`; the path of its review file; never a fix applied |

## A super bot's own task chats

For a long orchestrated task (`super-bot-setup.md`, "One chat per orchestrated task"), a super bot starts a chat on itself, never on a sub:

```sh
bash "<skill folder>/scripts/orca.sh" "<your folder>" orchestration send --to "bot:<its name>" --chat new --type handoff --subject "<task ID>: <title>" --body-file "<spec>"
```

The chat is titled from the subject. `orca.sh "<your folder>" bot chats` gives each chat's id, the only thing `--chat "<id>"` takes. Mail about one of the bot's items: `--to "bot:<its name>" --item "<n>"`. The chat you send from is refused.
