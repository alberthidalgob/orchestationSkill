# Project onboarding

The sub-orchestrator does this in its first task, before any change. It serves to learn the project's rules, how the project tests and documents, and to decide what the code session must not see.

## Project rules

1. Read the project's instruction files first: AGENTS.md, CLAUDE.md, CONTRIBUTING and similar files. They say what to read, what not to read, and how work is done. Follow them.
2. If the project has none of those files, look for rules in any instruction-like file before deciding it has none: notes for agents or contributors under any name, "Limits" or "Rules" sections inside specifications, folders left by other tools. Record in the map where the rules were found. If there are really none, use this list as a guide: README, the documentation, the test configuration and folders, and the harness or CI.
3. A project's rules apply only to that project. If project X forbids reading a folder and project H has no such rule, the ban does not apply to H. The reverse holds too: never bring rules or habits from another project into yours.
4. Anyone who reads a project respects its reading rules, the super included.

Your session does not open inside the project, so Claude Code does not load its instructions for you. Read them yourself, and read them again if your session restarts or is compacted.

Worker sessions do work inside the project, and their agent loads its own instruction file: Claude Code loads CLAUDE.md, other agents load AGENTS.md or their own file. Do not rely on it: the task specification always names the project's rule files the worker must read, whatever its agent.

## An orchestration that already exists

Before anything else, check whether someone is already working in the project:

- other sessions in the project or its worktrees: `orca.sh "{your folder}" terminal list`,
- worktrees you did not create: `orca.sh "{your folder}" worktree list`, `git -C "<project>" worktree list`,
- folders of another orchestration or tool, and notes left by it.

If you find any:

1. **Never touch running work:** do not stop, message or clean up sessions or worktrees you did not create.
2. **Tell the super,** who asks the user what to do: wait, work alongside (which parts are off limits), or take over.
3. **To take over:** the user asks the old orchestrator for a written handover (what is done, what is running, what is pending, its rules); you fold it into your map and your `state/` files, tagged `EXTRACTED` with the handover as source; the user closes the old sessions. You never close them.
4. Record the finding as a known issue and the user's choice as a decision.

## Conflicts with the cycle

A project rule can clash with the orchestrator's cycle. For example: the implementer writes the tests (TDD), or runs the tests before delivering, when the code session cannot see any test.

- The sub does not resolve the conflict on its own. It records it as a known issue (`reports.md`), links it from the map, and escalates it to the super, who decides with the user. The usual options for the user: keep the blind tests and adapt the project's rule for the orchestrated changes, or set the project's blind mode to `off` and follow its own way of working (`blind-tests.md`, "Blind mode").
- The decision applies only to that project. It stays in the map and in the report.

## What it produces

1. **`PROJECT-MAP.md`** in the sub's folder:
   - **Rules:** which rule files the project has. They are linked, not copied, so they do not go out of date.
   - **Conflicts with the cycle:** each conflict, as a link to its known issue and to the decision that resolved it.
   - **Tests:** where they are and which framework they use; the groups, which part of the project each group covers and which document it relates to; how to run one group and how to run them all.
   - **Documentation:** which documents describe tests and, in mixed documents, which sections describe behavior and which describe tests. Links to the known issues for the documentation gaps found (see below).
   - **Promotion:** how the project accepts new documentation and tests, and what its harness is.
   - **Contributing:** how a change enters the project, so every worker's branch, commit and pull request follows it (see "How the project takes contributions" below).
   - **Automation:** what the automation check found and what the user approved (see "Automation check" below).
   - **Fingerprints:** the SHA-256 of each file the map was built from (`memory.md`).

   Each fact in the map carries a confidence tag: `EXTRACTED` (cite the file), `INFERRED` or `AMBIGUOUS` (`memory.md`). An `AMBIGUOUS` fact goes to the super as a question before the map is approved.

   The map summarizes the structure, not the content of the tests. Only the sub, the super and the user read it.
2. **The `tests` and `promotion` blocks** of its `.orchestrator.json`, filled in from the map.

## Classifying the documentation

Each document, or each section of a mixed document, is one of two types:

- **Behavior:** describes what the system does. The code session and the test session read it.
- **Tests:** describes concrete tests: cases, test data, expected results or coverage. The code session never sees it.

When in doubt, classify it as tests. It is better for the code session to miss a piece of information, because it will ask for it, than to see a test.

If a behavior appears only in a test document, that is a documentation gap. The sub records it as a known issue and links it from the map. In the first change that touches that part, the spec session moves it to the right behavior document.

## Mixed documents

`git sparse-checkout` hides whole files, not sections. That is why a mixed document is hidden whole, and the code session receives a view with only its behavior sections.

1. The sub lists the document's visible sections in `test_docs`. It is an allowlist: a section that is not on the list stays hidden.
2. At the start of each change, the sub generates the view in `<sub folder>\views\<id>\`. It extracts the sections by their headings with `bash "{skill folder}/scripts/view.sh" "<document>" "<heading>"... > "<sub folder>/views/<id>/<name>.md"` (exact heading titles from `visible_sections`; a missing or repeated title is an error and writes no view), without rewriting them by hand, so the view stays faithful to the original.
3. The code session reads the view instead of the document.

## How the project takes contributions

The **Contributing** section of `PROJECT-MAP.md` answers, for this project only:

| Item | What to record | Example |
|------|----------------|---------|
| Prerequisites | Tools a worker needs to build and test | Supabase CLI, Docker running |
| Local setup | Commands to get a working copy that builds | `supabase start`, `supabase db reset` |
| Branches | Long-lived branches, the base for new work, the protected ones, naming | base `dev`; never commit to `main` or `dev`; `<type>/<slug>` |
| Commits | Format, types, scopes, language, trailers | Conventional Commits, scopes `ios`, `db`...; keep `Co-Authored-By` |
| Tests before a commit | Which suites, with which command, for which kind of change | `./test/run_tests.sh backend` for database changes |
| Pull requests | Target branch, title, body, merge strategy, who reviews | target `dev`; squash and merge; delete the branch |
| Checklist | The project's own checks before a pull request | RLS on new tables; no secrets; no personal data |
| Never commit | Files and data that must stay out | `.env`, `dataset/`, receipt images |

Where to find it, in this order: `CONTRIBUTING.md`; `AGENTS.md`, `CLAUDE.md`, README and docs; the pull request template and the CI configuration; then the git history (branch names, commit messages, merged pull requests). Each fact carries its confidence tag: from a document, `EXTRACTED` with the file; from the history only, `INFERRED`.

**If the project has no written contribution rules,** record what the history shows as `INFERRED`, and propose to the user, through the super, a task to write the project's `CONTRIBUTING.md` from it. Writing it is the user's decision: the sub never adds it on its own.

The base branch from this section is the `--base-branch` of every worktree the sub creates (`roles/sub.md`, step 4), unless the user or autonomous mode says otherwise (`autonomous-mode.md`). The rest reaches the workers through their task specification (`task-spec.md`, "Contributing").

## Automation check

Idea from Anthropic's claude-code-setup; our own text. Once per project, after the map's other sections, look for what could make the workers' work checkable by a command. **Read-only:** open the files, run nothing and install nothing.

- **Detect:** the manifests (`package.json`, `pyproject.toml`, `Cargo.toml`, `go.mod`...), the test runner, a linter or formatter and its config, CI files (`.github/workflows/`...), and an existing `.claude/` or `AGENTS.md` in the project.
- **Propose, through the super, at most one or two of each kind,** each with what it costs and what it checks:
  - a format or lint command for code workers to run before they commit (the project's own tool, already configured);
  - the command for one test group and for all of them, for the `tests` block (in blind mode it never reaches a code session);
  - a review focus for the `review` role, if the project has a known weak spot;
  - an MCP server only if the project already uses that service.
- **The user decides.** Nothing is added to the project without a task the user approved; a hook or a config file in the project's repository goes through a worker and the project's contribution rules.
- **Record** the findings, the proposals and the answers in the map's **Automation** section, with their confidence tags. A rejected proposal is not made again unless the project changes.

## An empty or new project

A new repository has no rules, docs or tests to map:

- Set `status: none` in the `tests` and `promotion` blocks (checked, nothing there yet), with `null` for every command and empty lists. `{}` would read as "onboarding not done".
- Each absence that matters (no tests, no CI, no rule files) is a known issue of the project, not a gap of the map.
- The fingerprints have only the tree line (`memory.md`).
- By default, propose writing `CONTRIBUTING.md` as the first task through the super. The owner can decline.
- The first implementation change defines the stack, the test framework and the docs layout in its design phase. After it, rebuild the map, set the blocks to `onboarded`, and the user approves the classification again.

## Approval and upkeep

- The super reviews the map and the `tests` and `promotion` blocks.
- The user approves the classification the first time, because it decides what the code session sees.
- At the start of each change, the sub checks that the map is still up to date by recomputing the fingerprints (`memory.md`), and rereads only the files whose hash changed. If the project's rules or test structure have changed, the sub updates the map and sends it to the super again. If the classification changes, the user approves it again.
