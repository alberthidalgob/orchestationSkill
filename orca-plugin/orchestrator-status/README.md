# Orchestrator Status for Orca

See the super's focus, pile counts and subs in Orca's status bar, in chat and in the terminal. Hover over the item for the full line. A warning marks pile items waiting for the user or a usage window at 90% or more. An error marks a gone sub session or a failed status refresh. If a refresh fails, the last good line stays visible and the tooltip marks it stale.

With a workspace active in Orca, press the item to open the Orchestrator Status sidebar. Expand the super and the subs to see focus, pile counts, open tasks, and any context and limits recorded by the skill. Context usage comes from the last available Claude terminal capture. Use **Refresh** to reread the workspace files.

## Load in Orca

Use Orca 1.4.300 or newer and the orchestrator skill from this checkout or a newer version. Run this command from the repository root.

```sh
orca plugin dev load ./orca-plugin/orchestrator-status --json
```

Orca reports `approval_required` and prints the approval command. Review the requested access and run that command with the fingerprint it printed.

```sh
orca plugin dev load ./orca-plugin/orchestrator-status --approve "<fingerprint>" --json
```

The trusted Node worker reads its own settings, local Orca workspace and agent information, and orchestrator files. It runs the skill's read-only status commands on the Orca host. The plugin leaves the workspace files untouched.

## Settings

Open **Settings → Plugins → Orchestrator Status**.

| Setting | Default and use |
| --- | --- |
| Super workspace path | Empty. Orca looks for the first local workspace or project with `"level": "super"` in `.orchestrator.json`. Set the absolute path to pick a specific super. |
| Bash path | Git Bash on Windows and `bash` on Linux and macOS. Set the executable path if Bash is installed elsewhere. |
| Poll interval (seconds) | 5 seconds. The status command runs at most once per interval. |
| Orchestrator skill folder | `~/.claude/skills/orchestrator`. Set this to the absolute path of `.claude/skills/orchestrator` in this checkout to use it directly. |

## Update

Update this checkout. Orca reloads the development plugin when its files change. If it misses a change, run this command.

```sh
orca plugin dev reload ./orca-plugin/orchestrator-status --json
```

If the reload asks for approval, review the access and use the new fingerprint from Orca.

```sh
orca plugin dev reload ./orca-plugin/orchestrator-status --approve "<fingerprint>" --json
```
