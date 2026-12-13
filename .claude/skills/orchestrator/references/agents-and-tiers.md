# Choosing the agent and the model


Every session you create runs an agent, and optionally a model and an effort level. They are the `--agent`, `--model` and `--effort` flags of `worker-start`.

- `--agent` takes an Orca agent id enabled on the worker server, such as `claude`, `codex`, `cursor`, `antigravity`, `muse`, `zcode` or `opencode`. Before choosing an agent for a session, run `bash "{skill folder}/scripts/orca.sh" "{your folder}" agent installed`: it lists the agent CLIs installed on this host with the id `--agent` takes (on Windows, never `where <cli>`: in PowerShell `where` is `Where-Object` and prints nothing; use `where.exe` if you need the path). If the agent is not listed, follow the fallback order below.
- `--model` is a provider model id. `--effort` requires `--model`. Some agents ignore both and use their own config (see the help).

**The skill never names a model.** It speaks of three **tiers**, and each agent's `tiers` block in `.orchestrator.json` maps them to that agent's models. Changing provider or model is changing that table, never the skill.

| Tier | For |
|------|-----|
| `light` | Reading, searching, extracting, running checks and reporting them |
| `standard` | Super, subs, writers of specifications, tests and code, integration, and reviews. For a spec or design review, use `strong` when `quota.sh --all` shows quota allows it. Otherwise use `standard` and record that decision. |
| `strong` | One step at a time, for a sub: design, a hard plan, or analyzing a failure |

**Which agent:** from highest to lowest priority:
1. What the user asked for in this task ("use Codex for the code session").
2. The `agents` block of the sub's `.orchestrator.json`, for its project's worker sessions.
3. The `agents` block of the super's `.orchestrator.json`.
4. If nothing is set: `claude`.

Before choosing a worker's agent and model, run `bash "{skill folder}/scripts/quota.sh" --all "{your folder}"`. Skip an agent marked `low` for that worker and try the next agent in the fallback order. An `unknown` reading leaves the agent eligible.

A new sub's block starts as a copy of the super's. Inherited entries are then local to the sub and win over later changes in the super until the super synchronizes them. Inside an `agents` block, a role key (`super`, `sub`, `spec`, `test`, `code`, `review`) wins over `default`. The `review` role should be another provider than the writers' (`references/sdd-cycle.md`, "Review").

**Which tier:**
- **Orchestrator defaults.** The super and the subs run `standard`. A sub uses `strong` for one step at a time: design, a hard plan, or the analysis of a failure. Reading and verifying use `light`. The super's own model is the user's choice. Every worker that writes (spec, test, code, integration) runs `standard`. Every session that only reads or runs and reports (reading documents and transcripts, searching, the verify session) runs `light`. A role's configured `tier` in `agents` takes precedence over these defaults. Change it with the user's OK.
- Since the worker does not do the thinking, its specification carries it: the decisions, the design and the exact scope come from the sub (`references/task-spec.md`).
- **A worker that fails the same task twice is not moved up a tier.** The sub splits the task into smaller ones, or thinks the hard part through itself and writes it into a new specification. Record it in the task's `decisions.md`.

**Which model:** `tiers[<agent>][<tier>]` gives the `model` and, optionally, the `effort`, which become `--model` and `--effort`:

```json
"tiers": {
  "claude": {
    "light":    { "model": "claude-haiku-5-5" },
    "standard": { "model": "claude-sonnet-5-5" },
    "strong":   { "model": "claude-opus-5-5", "effort": "high" }
  }
}
```

If the agent has no entry for that tier, launch it without `--model` (it uses its own default), tell the user and record it.

For Antigravity, run the read-only `agy models` once at setup. Use only the model ids it lists in `tiers.antigravity`.

For Codex, run `codex debug models` and keep JSON entries with `visibility` set to `list`. Verify each agent runs in Orca before putting it in the tiers. Before reporting an agent unavailable after a `--version` error, check `orca.sh "{your folder}" agent installed` and its recent sessions for evidence that another launcher works.

**Read cheap, understand strong.** Reading and understanding are two jobs, done by two tiers:
- **Reading** (`light`): going through files, logs, transcripts or long documents to find what matters. The reader returns **extracts, not conclusions**: each finding with its `path:line` and the decisive lines quoted verbatim, plus what it looked for and did not find.
- **Understanding** (the tier of the task, usually `strong`): deciding what the extracts mean. Whoever decides opens the original lines for anything a decision rests on, and never decides on a paraphrase alone.
- The reader follows the same reading rules as whoever sends it: project rules, and the blind rules of `references/blind-tests.md` (a reader for the code session never opens the test side).
- A short file you are going to decide on is read directly: a separate reader only pays off for bulky reading.

**Inside an orchestrator:** delegate bulky reading (onboarding, reports, transcripts for the audit, fingerprint checks) to subagents of the `light` tier when your agent supports subagents with their own model, or to a `light` worker when it does not (`references/agent-support.md`). Keep the decisions for yourself.

**When unsure of the tier, go up.** A wrong downgrade loses quality without anyone seeing it; a wrong upgrade only costs money.

**Rules:**
- **Orchestrators must run an agent that loads this skill.** Which agents do, and what is verified for each, is in `references/agent-support.md`. If the config or the user asks for another agent for a sub, warn the user and ask before launching.
- **Worker sessions can run any agent.** Not every agent loads the same instruction file. The task specification always names the project's rule files the worker must read. Small open models served through opencode, such as gpt-oss, may read and report only. Never assign them a worker that writes.
- **Different agents for the test and code sessions** make the blind tests more independent, because the two readings of the documentation do not share the same model's biases. Suggest it to the user, but do not impose it.
- Record the agent, tier, model and effort of each session in `state/sessions.md`, and its opening and closing in `reports/sessions-log.md`, which keeps where its transcript is (`references/reports.md`). Using an agent or a model that is not in the config is a decision: ask the user and record it. The one exception is the automatic retry of `launch.sh` with the agent's default model after an unknown-model rejection; the user still fixes the tier afterwards.

## Fallback order

When the chosen agent is low on quota or unavailable, try eligible agents in the order of the `fallback` array in the super's `.orchestrator.json`. The list contains agent ids and defaults to `["claude", "codex"]`. Keep the order in this list only.

