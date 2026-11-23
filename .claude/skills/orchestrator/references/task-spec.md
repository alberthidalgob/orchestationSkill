# Task specification

Template for every message that goes down a level: from the super to a sub, or from a sub to a worker session. Each specification must stand on its own, without context from other sessions.

## Template

```markdown
## Task: <short title>
**Task ID:** <YYYY-MM-DD-short-name>
**From:** <sending orchestrator>
**To:** <receiving sub or session>

### Goal
The concrete result to produce.

### Context
Only what is needed to do the task.

### Scope
Affected files, components or environment.

### Constraints
Invariants, compatibility, project rules that apply, and what must not be touched.

### Contract with other projects
Only if it applies: the agreed interface, data format and delivery order, citing the contract and its revision (`C-001 r2`, `memory.md`).

### Contributing
For a worker that commits: the project's rules from the **Contributing** section of `PROJECT-MAP.md` that apply to this task, written out, not linked: branch name, commit format and scope, the tests to run before committing, what must never be committed, and whether this worker opens a pull request (and to which branch) or leaves the commits for the sub. In blind mode, only what this worker may see: a code session never gets the commands to run the tests, even when the project asks for tests before every commit; that clash is a conflict with the cycle, settled with the user (`project-onboarding.md`, "Conflicts with the cycle").

### Ownership
What the receiver may edit, and nothing else.

### Acceptance criterion
The test, output or evidence that proves the task is done.

### How to report
Start every message you send up (reports, questions, escalations) with the task ID: `[<task ID>]`. One message per task. Routine reports are compact and start with their status (`done.`, `blocked.`, `ambiguous.`...); questions and anything to decide go in full sentences (`communication.md`).
- Three-sentence summary.
- Evidence (tests, outputs, paths).
- Modified files.
- Blockers or open questions.
```

## Rules

- Write the specification in complete sentences: it is the receiver's prompt, and a compressed prompt gives a worse result (`communication.md`).
- Do not include handles or contact details of other sessions on the same level.
- If the task depends on another project, describe the contract, not the other team.
- Questions always go up to the orchestrator that sent the task.
- Cite only rules of the receiver's project. Never carry over rules from another project.
- Every message going up starts with its task ID, so the super can tell which task it belongs to (`pile.md`).
- For a session that writes code (the `code` role), and a review of code, add to Constraints: "Follow `<skill folder>/references/code-rules.md`." Name the file; do not copy it. Its floor (validation at trust boundaries, data-loss handling, security) is never cleaned away.
- For a worker that runs builds or tests, add to Constraints: "Run long builds, test runs and diffs through `bash <skill folder>/scripts/squeeze.sh` (`context.md`, rule 3), and read the full output it saves only where its excerpt is not enough." Give logs as paths and short excerpts, never pasted whole.
