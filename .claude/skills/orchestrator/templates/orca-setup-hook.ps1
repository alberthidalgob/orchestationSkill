# Orca setup hook for a project orchestrated by the orchestrator skill.
# Runs in every new worktree of the project, before the agent starts.
# Turns off the automatic memory of the agents that have one, so blind sessions
# never share what they remember. Touches no tracked file of the project.

# Claude Code: local settings for this worktree only.
New-Item -ItemType Directory -Force -Path ".claude" | Out-Null
Set-Content -Path ".claude/settings.local.json" -Value '{ "autoMemoryEnabled": false }' -Encoding utf8

# Keep it out of git, through the repository's local exclude file (never committed).
$common = (git rev-parse --git-common-dir).Trim()
$exclude = Join-Path $common "info/exclude"
New-Item -ItemType Directory -Force -Path (Split-Path $exclude) | Out-Null
if (-not (Test-Path $exclude) -or -not (Select-String -Path $exclude -SimpleMatch ".claude/settings.local.json" -Quiet)) {
  Add-Content -Path $exclude -Value ".claude/settings.local.json"
}
