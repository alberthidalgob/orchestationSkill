# Code rules

For every session that writes code (the `code` role) and every session that reviews it (`review`, phase `code`). The project's own rules (`PROJECT-MAP.md`, the task's Constraints) win where they differ. The sub names this file in the specification; it does not copy it.

## Rules

1. **Read before writing.** Read the files you change and their neighbours first; match their style, structure and error handling, even where you would write it differently.
2. **Names say what a thing is.** A function says what it does, a variable what it holds. No `data`, `tmp`, `handle2` or abbreviations the project does not already use.
3. **Small functions, one job each.** If a function needs a comment to split it into parts, split it.
4. **Never swallow an error.** No empty `catch`, no `except: pass`, no ignored return codes. Handle it, or let it reach a layer that can.
5. **Build only what the task asks.** No speculative flags, options, parameters or layers "for later".
6. **Check that it exists.** Every import, function, flag and API you call exists in the version installed in this project. Look it up; do not write it from memory.
7. **No fake success.** Production code never returns canned data, stubs a result or prints "done" for work it did not do. Fixtures and mocks live in tests only.
8. **No new dependency for a few lines.** Add one only when the task needs it and the project's rules allow it; say so in the report.
9. **Remove what you made dead.** Code, imports and files your change left unused go in the same change. Leave dead code you did not touch, and mention it.
10. **A refactor keeps the behaviour.** Changing structure and changing behaviour are separate commits; the tests pass before and after a refactor.
11. **Comments say why, not what.** Delete comments that repeat the code; keep the ones that explain a choice or a constraint.
12. **Stay in scope.** Touch only the files the specification's Ownership allows. Anything else you see goes in the report, not in the diff.

## The floor

Cleanup never removes, whatever rule 3, 5 or 9 suggests: validation at trust boundaries (input, files, network), error handling that prevents data loss, security checks, and anything the user asked for.

## For reviewers

Check the diff against these rules and the floor. Rank findings by severity (`blocker`, `major`, `minor`; `sdd-cycle.md`, "Review"), each with its `path:line` and the rule it breaks. A style preference that no rule or project rule backs is not a finding.
