# Autonomous mode

In autonomous mode the orchestrators decide without asking the user. To make that safe, every change made in this mode goes to **prime branches**: copies of the branches in use, where the orchestrators can do and undo freely. The original branches are never touched until the user decides, branch by branch, what to keep.

## Start and end

- It starts only when the user asks for it explicitly ("autonomous mode", "you decide").
- It ends with "end autonomous mode".
- When it starts, the super records the decision and tells each sub involved. Each sub creates the primes of its project (see below).
- While it is active, you decide without asking, and you record each decision with its reason, as usual.

## Prime branches

**Rule:** in autonomous mode, every branch that would receive changes (commits, pushes or merges) has a prime, and the changes go to the prime, never to the original.

- **One prime per branch in use**, not per project. If one session works on branch A and another on branch B of the same project, there are two primes: A' and B'. Two sessions on the same branch share its prime.
- **When it is created:** when the mode starts, for every branch that is already in use; later, the first time a session needs to change another branch.
- **Name:** `<branch>-auto-<task ID>`, for example `feature/x` → `feature/x-auto-2026-11-08-short-name`. If the project has a branch naming convention, the name must still match it.
- **Sessions already working** move to the prime without losing anything: the sub tells each one (with `orca orchestration send`) to run `git switch -c <prime>` in its worktree. That takes their uncommitted changes and leaves the original branch as it was.
- **New sessions** start from the prime: `worker-start ... --base-branch <prime>`.
- **The prime becomes the base branch.** Work branches of the sessions branch off it, and their PRs target it.
- Primes are pushed to the remote without asking, so PRs can be opened against them.

Each sub keeps the table of its primes in `reports/branches.md`, updated in place:

```markdown
| Original | Prime | Created | Used by | Status |
|----------|-------|---------|---------|--------|
| feature/x | feature/x-auto-2026-11-08-short-name | 2026-11-08 10:20 | <handles> | active |
```

Status: `active`, `pending decision`, `integrated`, `discarded` or `kept`.

Branch and PR operations (creating a prime, opening, merging or closing a PR, deleting a branch) are not code edits: the sub may run them with `git` and `gh` in its project. It still never edits the project's files; worker sessions do that.

## What is allowed in autonomous mode

**Without asking, inside the primes only:**
- commits, pushes, PRs against a prime, merges into a prime, staggered PRs,
- reverting, resetting or rewriting the prime and its work branches,
- creating and closing the cycle's sessions,
- archiving specs inside the prime.

**Always needs the user's OK, even in autonomous mode:**
- anything that changes a branch that is not a prime: integrating into the original, PRs against it, merges into it,
- deleting a branch that was not created in this mode, or any prime outside the cleanup below,
- changes to databases or to production data (a branch does not isolate them),
- anything that leaves the repository: releases, deployments, publishing packages,
- the exceptions the user adds; record each one as a decision.

## When autonomous mode ends

1. Each sub marks its active primes as `pending decision` and reports to the super: for each pair original → prime, a summary of the diff (`git diff --stat <original>...<prime>`, plus what changed in words), the PRs merged into the prime, and its test results.
2. The super gives the user:
   - the list of decisions made in this mode, to review,
   - every pair original → prime, from every sub, with its summary.
3. **The user decides pair by pair:**
   - **Integrate:** a PR from the prime into the original, following the project's rules (review, merge strategy, CI).
   - **Keep:** leave the prime as it is, to continue later or decide another day.
   - **Discard:** throw the prime away.

   The user's choice for a pair authorizes the cleanup of that pair: do not ask again.
4. At every session start, the super lists the primes still `pending decision` or `kept`, so none is forgotten.

## Cleanup

### After integrating

Only once the PR from the prime into the original is **merged** (check its state with `gh pr view <number> --json state`; it must be `MERGED`):

1. Check that no session is still using the prime (`reports/sessions.md`). If one is, close it first.
2. Close every PR still open against the prime, with a comment pointing to the integration PR.
3. Delete the prime and the work branches created from it, locally and on the remote: `git branch -d <branch>` (use `-d`, not `-D`: git refuses if something is not merged, and then you stop and report it) and `git push origin --delete <branch>`.
4. Release the worktrees of this mode's sessions through Orca (see the `orca-cli` skill). Never remove a worktree by hand.
5. Delete the change folders and views of this task that are no longer needed (`.orchestrator/<id>/` if promotion has not already deleted it, `views/<id>/`).
6. Update `branches.md` (status `integrated`), `sessions.md` and `decisions.md`.

### After discarding

Discarding throws work away, so keep it recoverable:

1. Check that no session is still using the prime, as above.
2. Before deleting, tag its last commit and push the tag: `git tag archive/<prime> <prime>` and `git push origin archive/<prime>`. The work can be recovered from the tag.
3. Close every PR still open against the prime, without merging, with a comment saying it was discarded.
4. Delete the prime and its work branches, locally and on the remote. Here `git branch -D` is expected, because they are not merged.
5. Release the worktrees and delete the change folders and views, as above.
6. Update `branches.md` (status `discarded`, with the tag name), `sessions.md` and `decisions.md`.

Archive tags are deleted only when the user asks.

### Kept primes

Nothing is cleaned. The prime stays in `branches.md` with status `kept` until the user integrates or discards it.

### If something does not match

If cleanup finds something unexpected (the PR is not merged, `git branch -d` refuses, the prime has commits not on the remote, a session is still active), stop the cleanup of that pair and report it to the super, which takes it to the user. Never force it.
