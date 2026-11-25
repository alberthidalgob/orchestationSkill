# Atomization cycle: spec, design, plan, task, verify

The sub-orchestrator runs it on each task it receives from the super. The base format is OpenSpec. We add three ideas from SpecKit (`clarify`, `analyze` and `contracts/`) and our own mark: blind tests.

Status: alpha. Blind mode `instructed` is the default; `enforced` is pending (see "Blind mode").

## Principle 1: own folder and double harness

Each project has its own way of documenting and adding tests, and we cannot know them all. That is why the cycle is always the same:

1. We work in a change folder of our own, with our format.
2. We pass our quality harness: the blind tests.
3. We promote the documentation and the tests into the project, following its process.
4. We pass the project's own harness.

A change is done only when it passes both harnesses.

## Principle 2: blind tests

- **The test session** writes the tests reading only the behavior documentation: `proposal.md`, the specs, `contracts/` and the project documents that describe what the system does. It does not read `design.md` or `tasks.md`, because they describe the how: the tests would end up tied to internal decisions, and both sides would share the same design errors. It never sees the code.
- **The code session** writes the code reading the documentation. It sees no project test, neither the change's tests nor the existing ones, and it writes no tests.
- **The sub-orchestrator** is the only one who sees both sides. It has the tests run against the code by a verify session, and analyzes each failure.

How blind each session is depends on the project's blind mode (see "Blind mode" below).

This way the code and the tests are two independent readings of the same documentation. When they do not match, the failure can be in the code, in the test or in the documentation.

Blind tests do not catch a wrong spec: if it asks for something incorrect, both sessions follow it equally well and the tests pass. That is why the user approves the spec.

## Change folder

Path: `.orchestrator/<id>/` inside the project's worktree. `<id>` is the task ID, the same in the super and in the sub.

```
.orchestrator/<id>/
├── proposal.md
├── specs/<capability>/spec.md
├── contracts/               public interface
├── design.md
├── tasks.md
└── tests/                   blind tests
```

- The specs start from the documentation the project already has. They cite it and describe only what changes: added, modified or removed requirements.
- `contracts/` defines the public interface of the change: functions, endpoints, input and output formats, and errors. It is what the test session needs to work without seeing the code.
- The tests are written with the project's test framework, so they can run against its code.
- The code does not go here. The code session writes it directly into the project's code.
- The folder never reaches production: it is deleted during promotion, before the change is integrated.

## Who writes

The sub-orchestrator does not edit the project. Worker sessions write, each one in its own worktree.

- **Spec session:** phases 1 to 3, in the same session to keep the context. In phase 6 it promotes the documentation.
- **Test session:** phase 4a. In phase 6 it promotes the tests. It can be reused for all the tasks of the change: the sub starts it with `--keep-open` and closes it when the change is done.
- **Code session:** phase 4b. There can be several if there are independent tasks. The sub starts it with `--keep-open`, so a small fix can go back to it ("Fix rounds").

- **Review session:** reads what another session wrote and reports findings; it never edits (below, "Review").

Each session runs the agent of its role (`spec`, `test`, `code`, `review`), chosen with the rules in "Choosing the agent and the model" (`SKILL.md`). Different agents for the test and code sessions make the blind tests more independent.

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

**The default when the criteria hold.** The super or the sub checks the criteria and names them in the task's decision; it needs no OK for each task. The user can turn the short path off for the workspace: the super records it as a decision in its `reports\decisions.md` and says so in each task it sends (a sub does not read the super's folder). The user can also ask for the full cycle for one task, recorded in that task's `decisions.md`.

**What runs:**
- One worker writes the code and the tests, and runs the tests.
- One light verify session (or the sub itself) reviews the diff.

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

## Clarify and analyze

**Clarify (phase 1, before asking for spec approval):**
1. The spec session looks for ambiguous or incomplete areas in the spec and asks up to 5 targeted questions.
2. The questions go up the chain. The sub answers the technical ones about its project. Behavior or business questions reach the user through the super.
3. The answers are written into the spec. Only then is approval requested.

**Analyze (phase 3, before implementation):**
1. The sub checks consistency between the specs, `contracts/`, `design.md` and `tasks.md`, without changing anything.
2. It looks for requirements without a task, tasks without a requirement, contradictions, and terms used with different meanings.
3. If it finds problems, the work goes back to the relevant phase before phase 4.

## Blind mode

Each project sets how blind its sessions are, in the `blind` field of the sub's `.orchestrator.json`:

| Mode | What it means | Status |
|------|---------------|--------|
| `instructed` | Blind by instruction, by branch and by audit (below). The other side may be on disk, but the session is told what it may read, never receives the other side's branch, and the sub checks afterwards what it read. | **Default in the alpha** |
| `enforced` | The other side is not on disk at all: Orca creates each blind worktree already filtered with `git sparse-checkout`. | Pending: the sub prepares each worktree itself (`roles/sub.md`, step 4), so it could apply the filter there; until it does, no session is filtered |
| `off` | No blind tests: the project's own way of working (for example, TDD, where the implementer writes the tests). | For projects where the user resolved a rules conflict this way |

`off` is also the standard answer to a conflict with the cycle, such as a project that requires TDD: the user can choose it for that project (`project-onboarding.md`).

## How the change moves between sessions

Sessions share the change through branches of the project, never through the sub's folder:

- **Change branch** (`<id>`, or a prime in autonomous mode): the spec session commits the change folder there: proposal, specs, contracts, design and plan.
- **Tests branch** (`<id>-tests`): created from the change branch by the test session. The blind tests live only here, in `.orchestrator/<id>/tests/`.
- **Code branches** (`<id>-code-<task>`): created from the change branch by each code session. They never receive the tests branch.

`.orchestrator/<id>/` is committed on these branches, because that is how the sessions share it, and it is deleted in promotion. Before any PR into an original branch, the sub checks that `.orchestrator/` is not in it.

## Review

A review session reads the output of a phase and reports what is wrong or missing, against the phase's own rules and its acceptance criterion. It is a second opinion from another model, not a second author .

- **When:** after the phases the project's `review` setting lists (`.orchestrator.json`, `"review": { "phases": ["spec", "design", "plan", "tests", "code"] }`; default: `spec` and `code`). The sub reviews the result itself before it asks for a review; the review comes before the phase's approval.
- **Off switch** (the review session is the largest token cost). `"review": { "enabled": false }` in the super's `.orchestrator.json` turns it off for every sub created afterwards, because creation copies the review values into each sub's own file (a later change is made in each sub's copy); a sub's own `"enabled"` wins over the super's, and an empty `"phases": []` is off too. Before each phase the sub runs `bash <skill folder>/scripts/review.sh <its folder> <phase>`: `on` (exit 0) or `off: <why>` (exit 1). It reads the files every time, so a change needs no restart. To change it at runtime, on the user's word, the super edits the setting, commits, and tells each open sub with a `status` mail; the sub only reruns `review.sh` at its next phase. With review off the sub still reviews the result itself before the approval, and writes in the task's `decisions.md`: "Phase <phase>: no external review (review off: <review.sh's reason>)". Rules given to reviewers go to the code workers too, so the code follows them with review off: for code, `code-rules.md` (both get it named in their specification, `task-spec.md`).
- **Who:** the `review` role of the `agents` block. By default **a provider other than the writer's** (Claude writes, Gemini or Codex reviews): the same model tends to miss the same things. Tier `standard`; `strong` for the spec and the design, where a mistake costs the most.
- **Read-only:** a worktree from the branch it reviews. Its specification forbids editing, committing and pushing; the sub checks with `git -C <worktree> status` that it left nothing.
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
  For a worker that is not Claude, add `--provider <its agent>` before `--spec-file`, or the usage check reads the wrong limit. Omit `--agent`, `--model`, `--effort` and `--worktree`: it runs where the terminal is. The handle is the `terminal` of the worker's first start receipt. The start gets a new dispatch: record it in `state/sessions.md`.
- **Never `orchestration send --to dispatch:<id>` for this:** Orca answers `delivery: follow_up` and starts a new session with no context (`communication.md`, Messages to subs; `context.md`, "Giving a sub its next task").
- A worker that got more than a few small fixes is past the point of reuse: start a new one.

## What each blind session gets (`instructed` mode)

- **Test session:** a worktree from the change branch. Its task specification lists exactly what it may read: the behavior documents of the project, `proposal.md`, the specs, `contracts/` and the test infrastructure (configuration, fixtures, sample files). It must not open `design.md`, `tasks.md` or any code file.
- **Code session:** a worktree from the change branch, which holds no blind tests. Its specification forbids opening the project's test paths and test documents (the `tests` block of the sub's `.orchestrator.json`). **Mixed documents reach it inside its task specification:** the sub puts the view (only the behavior sections, extracted by `scripts/view.sh`, `project-onboarding.md`) in the specification file, so the session never needs the original.
- **Audit:** when a blind session finishes, the sub reads its transcript (`orca orchestration worker-read --dispatch <id> --source transcript`) and checks which files it opened. If it opened something forbidden, record a known issue, discard that session's work for the task and redo it with a new session. The audit is what makes `instructed` trustworthy until `enforced` exists.

The sub decides what each side must not see during project onboarding (`project-onboarding.md`), and records it in the `tests` block of its `.orchestrator.json`.

## Running the tests against the code

The sub does not edit the project, so it does not run tests itself. It launches a **verify session** (tier `light` or `standard`), which is not blind and writes nothing that is kept:

1. A new worktree from the code branch of the task.
2. It brings in the tests without merging: `git checkout <id>-tests -- .orchestrator/<id>/tests`.
3. It runs the task's test groups and reports the raw output to the sub only. It does not commit or push.
4. The sub releases it once it has the output, and analyzes the result (phase 5).

For the full run at the end of the change, the same session merges every code branch of the change first.

## Test groups

Each change runs only the tests of the part of the project it touches.

1. **Each project declares its groups** in the `tests` block of the sub's `.orchestrator.json`: the group's name, the document that defines it, the command to run one group, and the command to run them all.
2. **Each task in the plan declares its groups.** They are chosen from the documents the change modifies, not from the code. That way the choice does not break the blind tests.
3. **The verification of each task** runs only those groups.
4. **At the end of the change**, before promotion, run all the groups once: every existing project test, plus the blind tests of every task of the change. This catches damage in parts the change was not meant to touch, and later tasks that break earlier ones.

## Phase 5: verification (our harness)

1. Run only the task's test groups against the code.
2. Skip the failures already recorded as accepted known issues (`state/issues.md`): they are not failures of this change. For each other failure, decide where the problem is:
   - **Code:** the code does not do what the documentation asks.
   - **Test:** the test checks something the documentation does not ask for, or checks it wrongly.
   - **Documentation:** it is ambiguous, contradictory or incomplete, and that is why the code and the test read it differently.
3. Report to whoever is responsible:
   - **Code:** to the code session.
   - **Test:** to the test session.
   - **Documentation:** back to phase 1. If it affects the contract, it goes up to the super. Afterwards, the test session and the code session update their part.
4. **Even if everything passes the first time, review:**
   - that each scenario has at least one test,
   - what the tests cannot see.

   Because the tasks are small, the review is short.
5. Repeat until everything passes, with at most 3 correction rounds per task. If it still fails after the third round, escalate to the super with the history of the rounds.
6. When every task of the change passes, run the full suite once (see Test groups). Its failures are classified, reported and limited to 3 rounds in the same way.

## How to report a failure

The report explains the failure in terms of the documentation. It never gives the ready-made fix, and it never shows the content of the test or the code.

- **Bad:** "This test fails because it expects this; put this and you are done."
- **Good, to the code session:** "You do not meet requirement R, scenario S: the documentation asks for X and your code does not handle it."
- **Good, to the test session:** "The test for requirement R, scenario S checks Z, but the documentation asks for X."

Always cite the requirement and the scenario from the documentation, which both sessions can read.

## Phase 6: promotion (the project's harness)

1. **An integration session** (tier `standard`) creates the integration branch from the change branch and merges the code branches and the tests branch into it.
2. **The spec session** moves the documentation into the project's system on that branch. The content of `contracts/` goes where the project documents its interface (for example, an OpenAPI file).
3. **The test session** moves the tests into the project's structure on that branch, following its process for new tests.
4. `.orchestrator/<id>/` is deleted from that branch.
5. A verify session runs the project's harness on it. Its failures are classified and reported the same way as in phase 5.
6. The integration branch is what goes to the user for the PR into the original (or into the prime, in autonomous mode).

How each project accepts new documentation and tests is described in the `promotion` block of the sub's `.orchestrator.json`. The sub fills it in during project onboarding (`project-onboarding.md`).

Depending on the project's system:
- **OpenSpec:** the change folder moves to `openspec/changes/<id>/` and the tests to the project's suite. Harness: its tests and `/opsx:verify <id>`. If its configuration asks the implementer for TDD, that clashes with the blind tests: it is a rules conflict, resolved with the user (`project-onboarding.md`). Always pass the change name to every `/opsx` command, because some of them open a local question when it is missing, and a session launched by Orca cannot answer it.
- **SpecKit:** the change folder moves to `specs/<NNN-name>/` in its format, and the tests to the project's suite.
- **Own system:** the specs move to the documents where the project describes that behavior, and the tests to its test structure, following its process.
- **No system:** propose to the user to adopt the base format in the project. It is a change to the project and needs the user's OK.

In every case, the harness is the one given in the `promotion` block.

## Contracts between projects

When a change touches a contract between projects (`C-001 r2`, `memory.md`), each side tests its own half, and the super checks both before promotion:

- **Provider:** its test session writes **contract tests** that check the provider meets the contract: every operation, format and error in it.
- **Consumer:** its test session writes contract tests that check the consumer uses the contract correctly, against a **stub** built from the contract (it answers as the contract says). The consumer works against that stub until the provider delivers, so the delivery order agreed in the contract never blocks it.
- **Before promotion of either side**, the super asks both subs for the result of their contract tests on the same revision, and records it. If either fails, neither side is promoted.
- **End to end:** if both subs declare how to run their project together (`integration` in the `tests` block), the super asks the provider's sub for the provider's integration branch and has the consumer's sub run its contract tests against it, with a verify session, instead of the stub. Without that declaration, the check stays at the two halves, and the super tells the user.

## Parallelism

- Run in parallel only tasks with no dependencies between them.
- Two parallel sessions never edit the same files. If that cannot be guaranteed, each one works in its own worktree and the sub decides how to integrate them.

## Pending

- Package this cycle as a custom OpenSpec schema, reusable in every project.
- Study OpenSpec "Stores" (in beta) to host the change folder outside the project's repo.
