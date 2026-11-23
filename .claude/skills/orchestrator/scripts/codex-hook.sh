#!/usr/bin/env bash
# codex-hook.sh: the skill's hooks for Codex (templates/codex-hooks.json, references/agent-support.md).
#
#   codex-hook.sh reload [<workspace>]        SessionStart: the memory block as additionalContext
#   codex-hook.sh guard-cd [<workspace>]      PreToolUse: as guard-cd.sh
#   codex-hook.sh guard-records               PreToolUse: as guard-records.sh
#   codex-hook.sh precompact [<folder>]       PreCompact: as precompact.sh (the event is in the
#                                             codex binary's hook list; not yet seen to fire)
#
# The guards are the same scripts: Codex blocks a tool on exit 2 with the reason on
# stderr, as Claude Code does (codex 0.171), and gives the same tool_name, tool_input
# and cwd fields. Its shell tool and apply_patch are covered by guard-records.sh.
# The reload wraps reload.sh's text in Codex's SessionStart JSON.

export PATH="/usr/bin:/bin:$PATH"   # a hook run through cmd /c may start bash without them
here=$(cd "$(dirname "$0")" && pwd)
what=$1; shift 2>/dev/null
case "$what" in
  guard-cd) exec bash "$here/guard-cd.sh" "$@" ;;
  guard-records) exec bash "$here/guard-records.sh" "$@" ;;
  precompact) exec bash "$here/precompact.sh" "$@" ;;
  reload)
    text=$(bash "$here/reload.sh" "$@" 2>&1)
    [ -n "$text" ] || exit 0
    esc=$(printf '%s' "$text" | sed 's/\\/\\\\/g; s/"/\\"/g; s/\t/\\t/g; s/\r//g' | awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }')
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' "$esc"
    ;;
  *) echo "usage: codex-hook.sh reload|guard-cd|guard-records|precompact [<workspace>]" >&2; exit 2 ;;
esac
