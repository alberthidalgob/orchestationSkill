Read this before phase 5 (verification) or phase 6 (promotion) of the full cycle, or when you set a project's test groups. The cycle itself is in `sdd-cycle.md`.

# Test groups, verification and promotion

## Running the tests against the code

The sub does not edit the project, so it does not run tests itself. It launches a **verify session** (tier `light` or `standard`), which is not blind and writes nothing that is kept:

1. A new worktree from the code branch of the task.
2. It brings in the tests without merging: `git checkout "<id>-tests" -- ".orchestrator/<id>/tests"`.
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
