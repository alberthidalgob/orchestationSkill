# Task specification

Every message down a level is a self-contained specification. Generate it with:

```bash
bash "{skill folder}/scripts/spec.sh" "{kind}" "{your folder}" "{task ID}" --out "{file}"
```

Use `spec`, `tests`, `code`, `verify`, `review-tests` or `review-code` for the standard phases (`review` alone also works, without a phase). Use `generic` for a super-to-sub assignment or rare work such as toolchain setup, investigation or data deletion. Add sections inside the marked task section as needed. Without `--out`, the script prints to stdout.

The script fills the reporting rules, branch conventions and blind limits from the task ID and project configuration. Edit only the marked task section. Supply the goal, permitted context paths, scope and ownership, project constraints, and evidence required for acceptance. For cross-project dependencies, give the agreed interface, format and order with the contract revision (such as `C-001 r2`). Omit peer contact details and give questions to the sender.

The generated rules require writes inside the receiver's own worktree or folder, including through links and junctions, and the owner's OK for an outside default target.

For workers that commit, write out the applicable **Contributing** rules from `PROJECT-MAP.md`. Give the actual branch, commit format and scope, required checks, files never to commit, and PR destination or handoff. Blind limits apply to these instructions. Resolve a conflict between blind mode and required pre-commit tests with the user during onboarding (`project-onboarding.md`, "Conflicts with the cycle"). Give a code worker only the behavior extracts from mixed documents. Give log paths and short excerpts. Before you write the handoff, check the project's push and PR rule (`PROJECT-MAP.md`, the project's decisions). If the project does not allow the worker to push or open a PR, the specification says "Do not push, do not open a PR" and the handoff is the local branch.

Write in complete sentences. The specification is the receiver's prompt. One sub made 13 Write calls for specifications. Generate the fixed parts and fill the task section once.
