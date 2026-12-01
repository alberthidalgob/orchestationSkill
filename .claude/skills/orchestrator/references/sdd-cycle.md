# Atomization cycle: spec, design, plan, task, verify

The sub-orchestrator runs it on each task it receives from the super. The base format is OpenSpec. We add three ideas from SpecKit (`clarify`, `analyze` and `contracts/`) and our own mark: blind tests.

The rarer parts of the cycle have their own files. Read each one when its first line says:

- `blind-tests.md`: blind tests, blind mode and what each blind session gets.
- `change-folder.md`: the change folder, the branches that carry it, clarify and analyze.
- `verification.md`: test groups, running the tests, phase 5 (verification) and phase 6 (promotion).
- `contracts-and-parallelism.md`: contracts between projects and parallel tasks.
- `review-switch.md`: turning external reviews on or off.

## Principle 1: own folder and double harness

Each project has its own way of documenting and adding tests, and we cannot know them all. That is why the cycle is always the same:

1. We work in a change folder of our own, with our format.
2. We pass our quality harness: the blind tests.
3. We promote the documentation and the tests into the project, following its process.
4. We pass the project's own harness.

A change is done only when it passes both harnesses.

## Who writes

The sub-orchestrator does not edit the project. Worker sessions write, each one in its own worktree.

- **Spec session:** phases 1 to 3, in the same session to keep the context. In phase 6 it promotes the documentation.
- **Test session:** phase 4a. In phase 6 it promotes the tests. It can be reused for all the tasks of the change: the sub starts it with `--keep-open` and closes it when the change is done.
- **Code session:** phase 4b. There can be several if there are independent tasks. The sub starts it with `--keep-open`, so a small fix can go back to it ("Fix rounds").

- **Review session:** reads what another session wrote and reports findings; it never edits (below, "Review").

Each session runs the agent of its role (`spec`, `test`, `code`, `review`), chosen with the rules in `agents-and-tiers.md`. Different agents for the test and code sessions make the blind tests more independent.

Before dispatching each phase, run `spec.sh` with the matching kind and fill only the marked task section (`task-spec.md`). Use `generic` for work outside the standard kinds and add sections as needed.

## Phases

| Phase | Artifact | Content | Approved by |
|-------|----------|---------|-------------|
| 1. Spec | `proposal.md`, `specs/` and `contracts/` | Why and what. Requirements with SHALL/MUST and scenarios. The public interface goes in `contracts/`, precise enough to write tests without seeing the code. Run `clarify` before asking for approval. | The user, after the super checks the contract between projects |
| 2. Design | `design.md` | How. Technical decisions and alternatives. | Sub. If it touches the contract, it goes up to the super and the user. |
| 3. Plan | `tasks.md` | Atomization into very small tasks, so each verification is short. Order, dependencies, the test groups each task affects. Each task is small and precise enough for a `standard` worker: the decisions and the design are in the plan, not left to the worker (`SKILL.md`). Run `analyze` at the end. | Sub |
| 4a. Tests | `tests/` in the change folder | One or more tests per scenario. Each test names the requirement and the scenario it checks. It tests only the public interface. | Sub |
| 4b. Code | The project's code | Implements the tasks. No tests. | Sub |
| 5. Verify | Verification report | Our harness: the sub runs the task's test groups against the code, classifies each failure and reviews the result. At the end of the change, one full run. | Sub |
| 6. Promotion | Documentation and tests in the project's format | They move into the project's system, the change folder is deleted, and the project's harness runs. | Sub, then the super (integration between projects), then the user |

- Phases 4a and 4b depend only on the documentation, so they run in parallel.
- In autonomous mode, the orchestrator gives the user's approvals, and each one goes into the report.
- In autonomous mode, every change goes to prime branches, and integrating into the original branches always needs the user's OK (`autonomous-mode.md`).
- OpenSpec has no phase gates on purpose. The gates of this cycle are enforced by the orchestrator, not by the tool.

## Short path for small single-repo changes

The full cycle runs 8 to 12 sessions of about 50k tokens each before any useful work. A small change does not need it. The short path is cheaper, and it keeps the checks that matter.

**Criteria. All must hold:**
- One repo.
- No contract, API, schema or data format between projects changes.
- At most 5 files of code (tests are not counted).
- No data migration.

**The default when the criteria hold.** The super or the sub checks the criteria and names them in the task's decision; it needs no OK for each task. The user can turn the short path off for the workspace with `"short_path": false` in the super's `.orchestrator.json` (default `true`; a new sub copies it into its own file at creation, `create-sub-orchestrator.md`): the super records it as a decision in its `reports\decisions.md` and says so in each task it sends (a sub does not read the super's folder); an existing sub then sets the key in its own file. The user can also ask for the full cycle for one task, recorded in that task's `decisions.md`.

**The sub verifies a small diff itself, by default.** This is the main cost lever: no review worker for a small change. When the worker reports, the sub runs:

```bash
bash "<skill folder>/scripts/review.sh" short-path "<your folder>" ["<base>"]
```

It reads `git diff --stat "<base>"...HEAD`, and the folder's `short_path` key.
- `short path: ok`: at most 5 changed code files (tests are not counted) and none of them on a path of the sub's contracts: repo-relative paths or globs in a `Paths` column of the contracts table in its `memory.md` (or `memory/contracts.md`), or bullets under a `## Contract paths` heading there. The sub reads the diff and the test run itself, checks them against the task's acceptance criteria and `code-rules.md`, and records the verify, with the command's line, in the task's `decisions.md`.
- `short path: no (<reason>)`: the normal review (below, "Review"), and the reason goes in the task's `decisions.md`. A diff that grew past a criterion also switches the task to the full cycle (below).

**What runs:**
- One worker writes the code and the tests, and runs the tests.
- The sub itself verifies the diff when `review.sh short-path` prints `short path: ok`; a light verify session only when it prints `no`.

**What is skipped:**
- The separate spec session.
- Blind tests (`blind: off` for this task).
- The external spec review.
- Separate code sessions.

**What is never skipped:**
- The verify of the diff.
- The test run.
- Every record: decisions, reports, the pile and sessions.

**If the change grows past a criterion** during the work, stop and switch to the full cycle. Record the switch in the task's `decisions.md`.

## Review

A review session reads the output of a phase and reports what is wrong or missing, against the phase's own rules and its acceptance criterion. It is a second opinion from another model, not a second author .

- **When:** after the phases the project's `review` setting lists (`.orchestrator.json`, `"review": { "phases": ["spec", "design", "plan", "tests", "code"] }`; default: `spec` and `code`). The sub reviews the result itself before it asks for a review; the review comes before the phase's approval.
- **When a worker reports `worker_done`.** Run `bash "{skill folder}/scripts/review.sh" done-claim "{worktree}" "{base}" <the SHAs it gave>` before you review: a SHA reported as `missing`, or uncommitted files, sends the worker back.
- **Off switch:** `review.sh` before each phase, and how to turn reviews on or off: `review-switch.md`.
- **Who:** the `review` role of the `agents` block. By default **a provider other than the writer's** (Claude writes, Gemini or Codex reviews): the same model tends to miss the same things. Tier `standard` by default. A spec or design review uses `strong` when `quota.sh --all` shows its quota allows it; otherwise `standard`, recorded as a decision. A role's `tier` in the config wins.
- **Read-only:** a worktree from the branch it reviews. Its specification forbids editing, committing and pushing; the sub checks with `git -C "<worktree>" status` that it left nothing.
- **Blind limits:** a reviewer takes the side of what it reviews. Reviewing tests, it gets what the test session got and never the code; reviewing code, what the code session got and never the tests or the test documents. The audit of blind sessions applies to it too.
- **Its report:** `reports/tasks/<id>/review-<phase>-<round>.md` in the sub's folder (`-1`, `-2`...). Each finding: severity (`blocker`, `major`, `minor`), `path:line` or the requirement, what is wrong, why (the rule or the scenario it breaks), and a proposed fix. Findings are listed most severe first; a code review checks against `code-rules.md`. No finding without evidence; a claim of absence is checked once by the sub (`communication.md`).
- **What the sub does with it:** it decides on every finding (accept, reject with its reason) and writes the decisions under the findings. Accepted findings go to a writing worker with the review file in its specification ("Fix rounds", below).
- **Which provider:** reviews and test sessions run on another provider than the writer's when the `agents` block allows it (for example Codex for a Claude project). It spends a different plan, and another model finds different things.
- **Rounds:** at most two review rounds per phase. If blockers are left after the second, the sub stops, thinks the phase through itself or splits it, and asks the super; it does not start a third round.

## Fix rounds

- **A small fix reuses the worker that wrote the code.** That worker was opened with `--keep-open`, so its context is still cached and the fix costs less. Use it when the old context is still small and the fix is small.
- **Start a new worker** when the old context is already large (past `limits.context.reset`, `context.md`) or the fix is not small. Put the findings in its specification (a path to the review report).
- **How the sub sends more work to the kept worker:** the worker must have reported `worker_done` for its last task. Then, in its same terminal:
  ```
  bash "{skill folder}/scripts/launch.sh" "{your folder}" --spec-file "{spec file}" --task-title "{task ID}" --terminal "{the worker's term_…}"
  ```
  For a worker that is not Claude, add `--provider "<its agent>"` before `--spec-file`, so the usage check reads the right limit. With `--terminal`, `launch.sh` sends the handle and omits the agent, model, effort, worktree and creation options. The worker runs in its terminal's own workspace. The handle is the `terminal` of the worker's first start receipt. Record the new dispatch in `state/sessions.md`.
- **Never `orchestration send --to dispatch:<id>` for this:** Orca answers `delivery: follow_up` and starts a new session with no context (`communication.md`, Messages to subs; `context.md`, "Giving a sub its next task").
- A worker that got more than a few small fixes is past the point of reuse: start a new one.
