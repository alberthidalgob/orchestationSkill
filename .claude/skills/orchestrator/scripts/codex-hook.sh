#!/usr/bin/env bash
# codex-hook.sh: the skill's hooks for Codex (templates/codex-hooks.json, references/agent-support.md).
#
#   codex-hook.sh reload [<workspace>]        SessionStart: the memory block as additionalContext
#   codex-hook.sh guard [<workspace>]         PreToolUse: directory and record checks
#   codex-hook.sh guard-cd [<workspace>]      PreToolUse: directory check only (legacy)
#   codex-hook.sh guard-records               PreToolUse: record check only (legacy)
#   codex-hook.sh precompact [<folder>]       PreCompact: as precompact.sh (the event is in the
#                                             codex binary's hook list; not yet seen to fire)
#
# The guards are the same scripts: Codex blocks a tool on exit 2 with the reason on
# stderr, as Claude Code does (codex 0.171), and gives the same tool_name, tool_input
# and cwd fields. guard.sh checks its shell tool and apply_patch.
# The reload wraps reload.sh's text in Codex's SessionStart JSON.

export PATH="/usr/bin:/bin:$PATH"   # a hook run through cmd /c may start bash without them
script=${BASH_SOURCE[0]}
[[ $script == */* ]] || script=./$script
here=${script%/*}
what=$1; shift 2>/dev/null
case "$what" in
  guard) exec "$BASH" "$here/guard.sh" "$@" ;;
  guard-cd) exec "$BASH" "$here/guard.sh" --only cd "$@" ;;
  guard-records) exec "$BASH" "$here/guard.sh" --only records "$@" ;;
  precompact) exec bash "$here/precompact.sh" "$@" ;;
  reload)
    text=$(bash "$here/reload.sh" "$@" 2>&1 | LC_ALL=C tr -d '\000-\010\013\014\016-\037')
    [ -n "$text" ] || exit 0
    esc=$(printf '%s' "$text" | sed 's/\\/\\\\/g; s/"/\\"/g; s/'$'\t''/\\t/g; s/'$'\r''//g' |
      awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }')
    printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' "$esc"
    ;;
  *) echo "usage: codex-hook.sh reload|guard|guard-cd|guard-records|precompact [<workspace>]" >&2; exit 2 ;;
esac
