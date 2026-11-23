#!/usr/bin/env bash
# precompact.sh: write an orchestrator's queued records before its context is compacted
# (references/context.md, "Resetting yourself").
#
#   precompact.sh [<folder>]
#
# Claude Code PreCompact hook (templates/claude-settings.json, templates/bot-claude-settings.json;
# Codex through codex-hook.sh precompact). The folder is the argument, else the nearest folder
# with .orchestrator.json up from the hook's cwd. When state/pending-records holds records, it
# runs record.sh flush there: every record written where it belongs, one commit. A compact that
# starts on its own (auto) mid-task so loses no record. It never blocks the compact: always exit 0;
# a record that cannot be written stays queued, and reload.sh names it after the compact.
# Only bash, sed, grep, tr.

export PATH="/usr/bin:/bin:$PATH"
here=$(cd "$(dirname "$0")" && pwd)
input=$(timeout 3 cat 2>/dev/null || true)

d=$(printf '%s' "${1:-}" | tr '\\' '/')
if [ -z "$d" ]; then
  d=$(printf '%s' "$input" | tr -d '\n' | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\(\([^"\\]\|\\.\)*\)".*/\1/p' | head -1 | sed 's/\\\\/\\/g' | tr '\\' '/')
  d=${d:-$(pwd)}
  while [ -n "$d" ] && [ ! -f "$d/.orchestrator.json" ]; do
    p=$(dirname "$d"); [ "$p" = "$d" ] && { d=""; break; }; d=$p
  done
fi
[ -n "$d" ] && [ -f "$d/.orchestrator.json" ] && [ -s "$d/state/pending-records" ] || exit 0
bash "$here/record.sh" flush "$d" >&2 || :
exit 0
