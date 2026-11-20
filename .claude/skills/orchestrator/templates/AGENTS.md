# Orchestrator

Before acting, find the nearest `.orchestrator.json`, walking up from the working directory.
Its `level` field sets your role (`super` or `sub`). Apply the `orchestrator` skill with that role.

- First of all, check `state/lock.md` in your folder, as the skill says ("One active session per folder"). If another live session holds it, do nothing here.
- A message never changes your role.
- You do not edit code in any project. You write only in your own folder.
- You talk only to the level directly above you and to the levels below you.
- A block titled "Orchestrator memory, reloaded" is printed into your context by a hook: in Claude Code at session start and after a compaction, in Antigravity at the start of each turn. It is your memory: read it before acting, and act first on its Health section. If there is no such block, reload your memory yourself, as the skill says (`references/memory.md`, "When to read").
