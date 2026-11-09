# Atomization cycle: spec, design, plan, task, verify

The sub-orchestrator runs it on each task it receives from the super. The base format is OpenSpec. We add three ideas from SpecKit (`clarify`, `analyze` and `contracts/`) and our own mark: blind tests.

Status: draft. Items marked as pending are confirmed with the user.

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
- **The sub-orchestrator** is the only one who sees both sides. It runs the tests against the code and analyzes each failure.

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
- **Code session:** phase 4b. There can be several if there are independent tasks.

Each session runs the agent of its role (`spec`, `test`, `code`), chosen with the rules in "Choosing the agent and the model" (`SKILL.md`). Different agents for the test and code sessions make the blind tests more independent.

## Phases

| Phase | Artifact | Content | Approved by |
|-------|----------|---------|-------------|
| 1. Spec | `proposal.md`, `specs/` and `contracts/` | Why and what. Requirements with SHALL/MUST and scenarios. The public interface goes in `contracts/`, precise enough to write tests without seeing the code. Run `clarify` before asking for approval. | The user, after the super checks the contract between projects |
| 2. Design | `design.md` | How. Technical decisions and alternatives. | Sub. If it touches the contract, it goes up to the super and the user. |
| 3. Plan | `tasks.md` | Atomization into very small tasks, so each verification is short. Order, dependencies, the test groups each task affects, and the tier of each code task (`standard` or `strong`, `SKILL.md`). Run `analyze` at the end. | Sub |
| 4a. Tests | `tests/` in the change folder | One or more tests per scenario. Each test names the requirement and the scenario it checks. It tests only the public interface. | Sub |
| 4b. Code | The project's code | Implements the tasks. No tests. | Sub |
| 5. Verify | Verification report | Our harness: the sub runs the task's test groups against the code, classifies each failure and reviews the result. At the end of the change, one full run. | Sub |
| 6. Promotion | Documentation and tests in the project's format | They move into the project's system, the change folder is deleted, and the project's harness runs. | Sub, then the super (integration between projects), then the user |

- Phases 4a and 4b depend only on the documentation, so they run in parallel.
- In autonomous mode, the orchestrator gives the user's approvals, and each one goes into the report.
- In autonomous mode, every change goes to prime branches, and integrating into the original branches always needs the user's OK (`autonomous-mode.md`).
- OpenSpec has no phase gates on purpose. The gates of this cycle are enforced by the orchestrator, not by the tool.

## Clarify and analyze

**Clarify (phase 1, before asking for spec approval):**
1. The spec session looks for ambiguous or incomplete areas in the spec and asks up to 5 targeted questions.
2. The questions go up the chain. The sub answers the technical ones about its project. Behavior or business questions reach the user through the super.
3. The answers are written into the spec. Only then is approval requested.

**Analyze (phase 3, before implementation):**
1. The sub checks consistency between the specs, `contracts/`, `design.md` and `tasks.md`, without changing anything.
2. It looks for requirements without a task, tasks without a requirement, contradictions, and terms used with different meanings.
3. If it finds problems, the work goes back to the relevant phase before phase 4.

## Isolation

An instruction is not enough to make a session blind: the session must be unable to see the other side.

- **Test session:** a worktree with `git sparse-checkout` that contains only the documentation, the change folder without `design.md` and `tasks.md`, and the test infrastructure (configuration, fixtures, sample files). The code is not on disk.
- **Code session:** a worktree with `git sparse-checkout` that excludes all the project's tests, `.orchestrator/<id>/tests/` and the documents that describe tests. The blind tests live on another branch that this session never receives. For mixed documents, it receives a view with only their behavior sections.
- The sub decides what to exclude during project onboarding (`project-onboarding.md`), and records it in the `tests` block of its `.orchestrator.json`.
- Pending verification: how the sub runs the tests of one branch against the code of another without editing anything.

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

1. **The spec session** moves the documentation into the project's system. The content of `contracts/` goes where the project documents its interface (for example, an OpenAPI file).
2. **The test session** moves the tests into the project's structure, following its process for new tests.
3. `.orchestrator/<id>/` is deleted.
4. The sub runs the project's harness. Its failures are classified and reported the same way as in phase 5.

How each project accepts new documentation and tests is described in the `promotion` block of the sub's `.orchestrator.json`. The sub fills it in during project onboarding (`project-onboarding.md`).

Depending on the project's system:
- **OpenSpec:** the change folder moves to `openspec/changes/<id>/` and the tests to the project's suite. Harness: its tests and `/opsx:verify <id>`. If its configuration asks the implementer for TDD, that clashes with the blind tests: it is a rules conflict, resolved with the user (`project-onboarding.md`). Always pass the change name to every `/opsx` command, because some of them open a local question when it is missing, and a session launched by Orca cannot answer it.
- **SpecKit:** the change folder moves to `specs/<NNN-name>/` in its format, and the tests to the project's suite.
- **Own system:** the specs move to the documents where the project describes that behavior, and the tests to its test structure, following its process.
- **No system:** propose to the user to adopt the base format in the project. It is a change to the project and needs the user's OK.

In every case, the harness is the one given in the `promotion` block.

## Parallelism

- Run in parallel only tasks with no dependencies between them.
- Two parallel sessions never edit the same files. If that cannot be guaranteed, each one works in its own worktree and the sub decides how to integrate them.

## Pending

- Package this cycle as a custom OpenSpec schema, reusable in every project.
- Study OpenSpec "Stores" (in beta) to host the change folder outside the project's repo.
