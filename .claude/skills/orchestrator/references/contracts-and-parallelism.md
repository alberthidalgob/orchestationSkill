Read this when a change touches a contract between projects, or before you run tasks in parallel. The cycle itself is in `sdd-cycle.md`.

# Contracts and parallelism

## Contracts between projects

When a change touches a contract between projects (`C-001 r2`, `memory.md`), each side tests its own half, and the super checks both before promotion:

- **Provider:** its test session writes **contract tests** that check the provider meets the contract: every operation, format and error in it.
- **Consumer:** its test session writes contract tests that check the consumer uses the contract correctly, against a **stub** built from the contract (it answers as the contract says). The consumer works against that stub until the provider delivers, so the delivery order agreed in the contract never blocks it.
- **Before promotion of either side**, the super asks both subs for the result of their contract tests on the same revision, and records it. If either fails, neither side is promoted.
- **End to end:** if both subs declare how to run their project together (`integration` in the `tests` block), the super asks the provider's sub for the provider's integration branch and has the consumer's sub run its contract tests against it, with a verify session, instead of the stub. Without that declaration, the check stays at the two halves, and the super tells the user.

## Parallelism

- Run in parallel only tasks with no dependencies between them.
- Two parallel sessions never edit the same files. If that cannot be guaranteed, each one works in its own worktree and the sub decides how to integrate them.
