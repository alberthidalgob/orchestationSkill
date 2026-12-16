# Orchestrator Status for Orca

See the super's focus, pile counts and subs in Orca's status bar, in chat and in the terminal. Hover over the item for details. A warning marks pile items waiting for the user or a usage window at 90% or more. An error marks a gone sub session or a failed status refresh. If a refresh fails, the last good line stays visible and the tooltip marks it stale. The tooltip and panel header show the reason. `orca plugin logs` records a line when the reason changes.

With a workspace active in Orca, press the item to open the Orchestrator Status sidebar. Expand the super and the subs to see focus, pile counts, open tasks, and any context and limits recorded by the skill. Context usage comes from the last available Claude terminal capture. Use **Refresh** to reread the workspace files.

## Install in Orca

Use Orca 1.4.300 or newer and the orchestrator skill from this checkout or a newer version. Use the plugin folder's absolute path on the Orca host.

```sh
orca plugin install "<checkout>/orca-plugin/orchestrator-status" --json
```

Orca reports `approval_required` and prints the command to run after you review the requested access. Run the approval command yourself.

## Security

The trusted Node worker reads its settings, Orca workspace, project and session information, and the workspace's configuration, focus, tasks, locks, caches and pile files. On each poll it runs `scripts/statusline.sh` (which calls `pile.sh`) and `scripts/quota.sh --all` from the configured skill folder with Orca's environment and your user permissions, even when no agent is open. Keep that folder writable only by trusted users and agents. The status bar tooltip shows the resolved skill folder, including the target of a link or junction.

## Settings

Open **Settings → Plugins → Orchestrator Status**.

| Setting | Default and use |
| --- | --- |
| Super workspace path | Empty. Orca looks for a single local workspace or project with `"level": "super"` in `.orchestrator.json`. Set the absolute path to pick a specific super. |
| Bash path | Empty. On Windows the plugin checks Git for Windows in Program Files, Program Files (x86), LocalAppData Programs and near `git.exe` on `PATH`. On Linux and macOS it uses `bash`. Set the absolute executable path for a custom install. |
| Poll interval (seconds) | 5 seconds. The status command runs at most once per interval. |
| Orchestrator skill folder | `~/.claude/skills/orchestrator`. Set this to the absolute path of `.claude/skills/orchestrator` in this checkout to use it directly. |

## Update

Orca installs a copy of the plugin folder. Review the new files and run this command yourself, since Orca keeps the existing approval without a prompt when an update asks for no new access.

```sh
orca plugin update local.orchestrator-status --json
```

If the update asks for approval, review the access and use the new fingerprint from Orca.

Use `orca plugin dev load "<checkout>/orca-plugin/orchestrator-status"` only for active plugin development. A dev-loaded folder overrides the installed copy, and later code edits run without another approval. Remove any development entry for this plugin in **Settings → Plugins → Development folders** to use the installed copy.
