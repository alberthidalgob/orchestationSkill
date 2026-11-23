#!/usr/bin/env bash
# guard-records.sh: refuse a hand edit of an orchestrator's records; record.sh writes them.
#
# Claude Code PreToolUse hook for Edit|Write|MultiEdit and Bash|PowerShell
# (templates/claude-settings.json, templates/bot-claude-settings.json). Writing a record by hand
# costs several calls on a large context and drifts from the format (seen in the alpha: 112
# hand-appended debug lines, 16 closed sessions left in state/sessions.md). One record.sh call
# writes the right file in the right format, with the clock's time, and commits it
# (references/reports.md, "Records"; references/context.md, "Keep the context from growing").
#
# Guarded, in a folder with .orchestrator.json: reports/debug.log, reports/decisions.md,
# reports/tasks/<task>/decisions.md, reports/index.md, reports/sessions-log.md,
# state/sessions.md, state/tasks.md, and the queue state/pending-records (with its decision
# bodies in state/pending-records.d/).
#   - Edit / Write / MultiEdit of one of them: refused, unless Write creates a file that is missing.
#   - A shell command that names one of them and writes (>, >>, tee, sed -i, perl -i,
#     Add-Content, Set-Content, Out-File, Clear-Content, mv): refused, unless it runs
#     record.sh or orca.sh. Reading them (cat, grep, tail, git) is never refused.
# It guides the flow; it is not a sandbox. Exit 2 with the reason blocks the call and shows the
# reason to the model; anything else is exit 0, silently. Never blocks on its own failure.
# Only bash, sed, grep, tr.

export PATH="/usr/bin:/bin:$PATH"
input=$(timeout 3 cat 2>/dev/null || true)
[ -n "$input" ] || exit 0

jstr() { # JSON string value of a key, unescaped (\" and \\)
  printf '%s' "$input" | tr -d '\n' \
    | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\(\([^\"\\\\]\|\\\\.\)*\)\".*/\1/p" | head -1 \
    | sed 's/\\"/"/g; s/\\\\/\\/g'
}

rec='(reports/(debug\.log|decisions\.md|tasks/[^/[:space:]"'\'']+/decisions\.md|index\.md|sessions-log\.md)|state/((sessions|tasks)\.md|pending-records(\.d/[^/[:space:]"'\'']+)?))'

use() { # the record.sh command for a record path
  case "$1" in
    *debug.log) echo 'record.sh debug <folder> "<command>" "<answer fields>" (or run the Orca command through orca.sh)' ;;
    *decisions.md) echo 'record.sh decision <folder> <task ID> "<title>" "<decided by>" <yes|no>, with the body on stdin' ;;
    *index.md|*tasks.md) echo 'record.sh task <folder> <task ID> "<status>" ["<title>" "<projects>"]' ;;
    *sessions-log.md|*sessions.md) echo 'record.sh session open|set|close <folder> ...' ;;
    *pending-records*) echo 'record.sh --queue <debug|decision|task|session> ... to queue one, record.sh flush <folder> to write them' ;;
  esac
}
refuse() {
  echo "Refused by the orchestrator skill (guard-records.sh): $1 is a record and is written by record.sh, in one call that also commits it. Use: bash <skill folder>/scripts/$(use "$1"). See the head of scripts/record.sh and references/reports.md, \"Records\"." >&2
  exit 2
}
owned() { # is there a .orchestrator.json up from the record's folder?
  local d; d=$(dirname "$1")
  while [ -n "$d" ] && [ "$d" != / ] && [ "$d" != . ]; do
    [ -f "$d/.orchestrator.json" ] && return 0
    case "$d" in [A-Za-z]:|/[a-z]) return 1 ;; esac
    d=$(dirname "$d")
  done
  return 1
}

tool=$(jstr tool_name)
cwd=$(jstr cwd | tr '\\' '/'); cwd=${cwd:-$(pwd)}

case "$tool" in
  Edit|Write|MultiEdit)
    p=$(jstr file_path | tr '\\' '/'); [ -n "$p" ] || exit 0
    case "$p" in /*|[A-Za-z]:*) ;; *) p="$cwd/$p" ;; esac
    printf '%s' "$p" | grep -q -i -E "(^|/)$rec\$" || exit 0
    owned "$p" || exit 0
    [ "$tool" = Write ] && [ ! -e "$p" ] && exit 0   # creating a missing record is fine
    refuse "$(printf '%s' "$p" | grep -o -i -E "$rec\$")"
    ;;
  apply_patch)   # Codex edits with a patch: "*** Update File: <path>" or "*** Delete File: <path>"
    # the patch is one JSON string: its lines are separated by a literal \n
    { jstr command; jstr input; jstr patch; } | sed 's/\\n/\n/g' | tr '\\' '/' |
      sed -n -E 's/^\*\*\* (Update|Delete) File: *//p; s/^\*\*\* Move to: *//p' | tr -d '\r' |
      while read -r p; do
        case "$p" in /*|[A-Za-z]:*) ;; *) p="$cwd/$p" ;; esac
        printf '%s' "$p" | grep -q -i -E "(^|/)$rec\$" && owned "$p" && refuse "$(printf '%s' "$p" | grep -o -i -E "$rec\$")" || :
      done || exit 2   # refuse ends the loop's subshell with 2
    ;;
  Bash|PowerShell|exec|shell|shell_command|local_shell)
    c=$(jstr command | tr '\\' '/'); [ -n "$c" ] || exit 0
    printf '%s' "$c" | grep -q -E '(record|orca)\.sh' && exit 0
    hit=$(printf '%s' "$c" | grep -o -i -E "$rec" | head -1); [ -n "$hit" ] || exit 0
    printf '%s' "$c" | grep -q -i -E '>|(^|[^[:alnum:]_-])(tee|mv|Add-Content|Set-Content|Out-File|Clear-Content|ac|sc)([^[:alnum:]_-]|$)|sed[[:space:]]+(-[a-zA-Z]*[[:space:]]+)*-[a-zA-Z]*i|perl[[:space:]]+-[a-zA-Z]*i' || exit 0
    # 2>&1, 2>/dev/null and > into another file are not writes to the record: look at each redirect's target.
    if ! printf '%s' "$c" | grep -q -i -E '(^|[^[:alnum:]_-])(tee|mv|Add-Content|Set-Content|Out-File|Clear-Content|ac|sc)([^[:alnum:]_-]|$)|sed[[:space:]]+(-[a-zA-Z]*[[:space:]]+)*-[a-zA-Z]*i|perl[[:space:]]+-[a-zA-Z]*i'; then
      printf '%s' "$c" | grep -o -i -E ">>?[[:space:]]*[\"']?[^[:space:]\"'|;&]*" | grep -q -i -E "$rec" || exit 0
    fi
    refuse "$hit"
    ;;
esac
exit 0
