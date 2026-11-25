Read this when a change takes the full cycle (not the short path): the change folder, the branches that carry it, and clarify and analyze. The cycle itself is in `sdd-cycle.md`.

# Change folder and branches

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

## How the change moves between sessions

Sessions share the change through branches of the project, never through the sub's folder:

- **Change branch** (`<id>`, or a prime in autonomous mode): the spec session commits the change folder there: proposal, specs, contracts, design and plan.
- **Tests branch** (`<id>-tests`): created from the change branch by the test session. The blind tests live only here, in `.orchestrator/<id>/tests/`.
- **Code branches** (`<id>-code-<task>`): created from the change branch by each code session. They never receive the tests branch.

`.orchestrator/<id>/` is committed on these branches, because that is how the sessions share it, and it is deleted in promotion. Before any PR into an original branch, the sub checks that `.orchestrator/` is not in it.

## Clarify and analyze

**Clarify (phase 1, before asking for spec approval):**
1. The spec session looks for ambiguous or incomplete areas in the spec and asks up to 5 targeted questions.
2. The questions go up the chain. The sub answers the technical ones about its project. Behavior or business questions reach the user through the super.
3. The answers are written into the spec. Only then is approval requested.

**Analyze (phase 3, before implementation):**
1. The sub checks consistency between the specs, `contracts/`, `design.md` and `tasks.md`, without changing anything.
2. It looks for requirements without a task, tasks without a requirement, contradictions, and terms used with different meanings.
3. If it finds problems, the work goes back to the relevant phase before phase 4.

## Pending

- Package this cycle as a custom OpenSpec schema, reusable in every project.
- Study OpenSpec "Stores" (in beta) to host the change folder outside the project's repo.
