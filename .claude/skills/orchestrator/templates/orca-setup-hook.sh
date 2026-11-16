#!/usr/bin/env sh
# Orca setup hook for a project orchestrated by the orchestrator skill.
# Runs in every new worktree of the project, before the agent starts.
# Turns off the automatic memory of the agents that have one, so blind sessions
# never share what they remember. Touches no tracked file of the project.
set -e

# Claude Code: local settings for this worktree only.
mkdir -p .claude
printf '{ "autoMemoryEnabled": false }\n' > .claude/settings.local.json

# Keep it out of git, through the repository's local exclude file (never committed).
exclude="$(git rev-parse --git-common-dir)/info/exclude"
mkdir -p "$(dirname "$exclude")"
grep -qxF '.claude/settings.local.json' "$exclude" 2>/dev/null || echo '.claude/settings.local.json' >> "$exclude"
