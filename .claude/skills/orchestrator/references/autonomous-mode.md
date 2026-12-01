# Autonomous mode

In autonomous mode the orchestrators decide without asking the user. To make that safe, every change made in this mode goes to **prime branches**: copies of the branches in use, where the orchestrators can do and undo freely. The original branches are never touched until the user decides, branch by branch, what to keep.

Outside autonomous mode, a push, PR or merge the user approved in the conversation is run by the orchestration, not by the user (`rules.md`, "Decisions").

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
- **The sub creates the prime** from the current tip of the original and pushes it.
- **Sessions already working** move over without losing anything: the sub tells each one (with `orchestration send` through `orca.sh`) to run `git switch -c "<work branch>"` in its worktree. That takes their uncommitted changes to a new work branch and leaves the original as it was. Their PR targets the prime.
- **New sessions** start from the prime: their worktree is created with `--base-branch "<prime>"` (`roles/sub.md`, step 4).
- **The prime becomes the base branch.** Work branches of the sessions branch off it, and their PRs target it.
- Primes and work branches are pushed to the remote without asking, so PRs can be opened against the primes.
- **A prime is never reused.** Each run of autonomous mode creates new primes from the current tip of the originals (see "A new run with old primes").

## Everything enters a prime through a PR

- Nobody commits directly to a prime. Every change reaches it as a PR from a work branch, merged into the prime.
- **The PR is the unit of integration.** When the user integrates only part of a prime, that part is a list of PRs.
- Each PR states the earlier PRs it depends on, taken from the dependencies in `tasks.md` (for example `Depends on: #12`).
- **Undo through PRs too:** to undo a merged PR, merge a revert PR. Never reset, rebase or force-push a prime: that would break the record of what it contains. Work branches can be rewritten freely before their PR is merged.

## Branch record

Each sub keeps its primes in `state/branches.md`, updated in place:

```markdown
| Original | Prime | Created | Used by | Status |
|----------|-------|---------|---------|--------|
| feature/x | feature/x-auto-2026-11-08-short-name | 2026-11-08 10:20 | <handles> | active |

### feature/x-auto-2026-11-08-short-name
| PR | Title | Depends on | In original |
|----|-------|------------|-------------|
| #12 | add endpoint X | — | yes, via #20 |
| #13 | validate format X | #12 | yes, via #20 |
| #15 | cache results | #12 | no |
```

- Status: `active`, `pending decision`, `partially integrated`, `integrated`, `discarded`, `kept` or `carried` (its pending PRs were moved to a newer prime).
- "In original" says whether the PR is already in the original branch, and through which integration PR.
- Track integration by PR number, not by commit SHA: cherry-picks change the SHAs. To double-check, `git cherry "<original>" "<prime>"` marks with `-` the commits whose content is already in the original.

Branch and PR operations (creating a prime, opening, merging or closing a PR, deleting a branch) are not code edits: the sub may run them with `git` and `gh` in its project. It still never edits the project's files; worker sessions do that.

## What is allowed in autonomous mode

**Without asking, inside the primes only:**
- commits and pushes on work branches, PRs against a prime, merges into a prime, staggered PRs,
- revert PRs on a prime, and rewriting work branches before their PR is merged,
- creating and closing the cycle's sessions,
- archiving specs inside the prime.

**Always needs the user's OK, even in autonomous mode:**
- anything that changes a branch that is not a prime: integrating into the original, PRs against it, merges into it,
- deleting a branch that was not created in this mode, or any prime outside the cleanup below,
- changes to databases or to production data (a branch does not isolate them),
- anything that leaves the repository: releases, deployments, publishing packages,
- the exceptions the user adds; record each one as a decision.

## When autonomous mode ends

1. Each sub marks its active primes as `pending decision` and reports to the super: for each pair original → prime, a summary of the diff (`git diff --stat "<original>...<prime>"`, plus what changed in words), its test results, and the list of PRs merged into the prime with their dependencies:

   ```
   B' → B   (5 PRs)
     #12 add endpoint X        depends on: —
     #13 validate format X     depends on: #12
     #14 refactor logs         depends on: —
     #15 cache results         depends on: #12
     #16 load tests            depends on: #15
   ```
2. The super gives the user:
   - the list of decisions made in this mode, to review,
   - every pair original → prime, from every sub, with its summary and its list of PRs.
3. **The user decides pair by pair:**
   - **Integrate all:** a PR from the prime into the original, following the project's rules (review, merge strategy, CI).
   - **Integrate part:** the user picks PRs (see "Partial integration").
   - **Keep:** leave the prime as it is, to continue later or decide another day.
   - **Discard:** throw the prime away.

   The user's choice for a pair authorizes the work and the cleanup that follow from it: do not ask again. Merging the final PR into the original still needs the user's OK.
4. At every session start, the super lists the primes still `pending decision`, `partially integrated` or `kept`, so none is forgotten.

## Partial integration

1. **Check the dependencies.** If the user picks a PR without one it depends on (for example #15 without #12), say so and propose either adding #12 or dropping #15. Never integrate a PR without what it needs.
2. **A worker session builds the integration branch:** it branches off the current original, cherry-picks the picked PRs in their merge order, and resolves any conflicts with what changed in the original since. Resolving conflicts edits code, so a worker does it, never the sub.
3. The sub runs the project's tests on the integration branch and treats failures as in verification (`verification.md`).
4. The PR from the integration branch into the original is opened; merging it needs the user's OK.
5. Once it is merged, mark those PRs as integrated in `branches.md`. The prime is not touched: it becomes `partially integrated`, with the remaining PRs still pending.
6. Clean up the integration branch and its worker's worktree. The prime is cleaned up only when none of its PRs is pending any more (all integrated, or the rest discarded or carried).

## A new run with old primes

The original may move on after a prime is created (the user keeps working on it in normal mode), and autonomous mode may start again later.

- **Never reuse an old prime.** It may hold PRs already in the original through cherry-picks with other SHAs: joining it with the current original would duplicate changes and cause conflicts. Always create a new prime from the current tip of the original; its name carries the new task ID.
- **If an old prime of the same original still has pending PRs**, ask the user when the mode starts, before creating the new prime:

  ```
  There is an earlier prime of B with 2 PRs not integrated (#15, #16).
    1. Start clean from B (the old prime stays as it is)
    2. Carry #15 and #16 into the new prime
    3. Discard the old prime (with an archive tag)
  ```

  - **Carry:** a worker session cherry-picks the pending PRs onto a work branch off the new prime, resolves conflicts with what changed in the original, and opens one PR into the new prime per carried PR, keeping the dependencies. Then the old prime becomes `carried` and is cleaned up as discarded (with its archive tag), since its work now lives in the new prime.
- **If the original moves on while a prime is alive**, the prime is not updated on its own. If the sub needs the new commits, it may merge the original into the prime through a PR, since that only changes the prime. Otherwise, conflicts are resolved at integration time, on the integration branch, never on the original.

## Cleanup

### After integrating

Only once the PR from the prime into the original is **merged** (check its state with `gh pr view "{number}" --json state`; it must be `MERGED`):

1. Check that no session is still using the prime (`state/sessions.md`). If one is, close it first.
2. Close every PR still open against the prime, with a comment pointing to the integration PR.
3. Delete the prime and the work branches created from it, locally and on the remote: `git branch -d "<branch>"` (use `-d`, not `-D`: git refuses if something is not merged, and then you stop and report it) and `git push origin --delete "<branch>"`.
4. Release the worktrees of this mode's sessions through Orca (see the `orca-cli` skill). Never remove a worktree by hand.
5. Delete the change folders and views of this task that are no longer needed (`.orchestrator/<id>/` if promotion has not already deleted it, `views/<id>/`).
6. Update `branches.md` (status `integrated`), `sessions.md` and `decisions.md`.

### After discarding

Discarding throws work away, so keep it recoverable:

1. Check that no session is still using the prime, as above.
2. Before any branch is deleted, tag the prime's last commit (`git tag "archive/<prime>" "<prime>"`) and, next to it, the tip of every work branch that is not merged into the prime (`git tag "archive/<prime>/<work branch>" "<work branch>"`). Push all these tags (`git push origin "archive/<prime>" "archive/<prime>/<work branch>"...`) as part of the same approved discard. Work that sits only in a pending PR's branch can then be recovered from its tag.
3. Close every PR still open against the prime, without merging, with a comment saying it was discarded.
4. Delete the prime and its work branches, locally and on the remote. Here `git branch -D` is expected, because they are not merged.
5. Release the worktrees and delete the change folders and views, as above.
6. Update `branches.md` (status `discarded`, with the tag names), `sessions.md` and `decisions.md`. The record lists every archive tag, the prime's and each work branch's.

Archive tags are deleted only when the user asks.

### After a partial integration, or a carry

When none of the prime's PRs is pending any more, clean it up **as discarded** (archive tag, then `git branch -D`). `git branch -d` would refuse anyway: the PRs reached the original through cherry-picks, with other SHAs. Before deleting, check that every PR in its table is integrated, discarded or carried, and that `git cherry "<original>" "<prime>"` shows no `+` commit outside those. If anything is unaccounted for, stop and report it.

### Kept primes

Nothing is cleaned. The prime stays in `branches.md` with status `kept` until the user integrates or discards it.

### If something does not match

If cleanup finds something unexpected (the PR is not merged, `git branch -d` refuses, the prime has commits not on the remote, a session is still active), stop the cleanup of that pair and report it to the super, which takes it to the user. Never force it.
