#!/usr/bin/env bash
# orca.sh: run one Orca command for an orchestrator, record it and give back only what matters
# (references/context.md, "Keep the context from growing"; references/orca-commands.md, debug mode).
#
#   orca.sh <folder> [--full] <orca arguments...>
#   orca.sh <folder> orchestration worker-start --spec-file s.md --task-title "T-1" ...
#
# It adds --json, runs orca with MSYS_NO_PATHCONV=1 (Git Bash would turn "/clear" or "/x" into
# a Windows path, SI-015), saves the whole answer to a file of its own, and prints:
#   - for an action (start, send, ask, reply, create, remove...): one line with its key fields
#     (ok, IDs, handles, state, delivery, error code and message) and the path of the whole answer;
#   - for a read (check, worker-read, worker-show, read, list, show, inbox, status, get) or with
#     --full: the whole answer.
# A read is known by its command words (the arguments before the first flag), never by a flag's
# value: "send --type status" is an action. Orca's stderr is kept apart from the answer, and is
# shown only when the command failed.
# In debug mode ("debug": true in the folder's .orchestrator.json) it appends the command and the
# key fields to reports/debug.log with the clock's time, and commits it, as record.sh debug does.
# The exit code is orca's. Never put a secret in a command: it would be logged.
# Only bash, grep, sed, tr, head, cut, mktemp, find.

export PATH="/usr/bin:/bin:$PATH"
here=$(cd "$(dirname "$0")" && pwd)

[ $# -ge 2 ] || { echo "usage: orca.sh <folder> [--full] <orca arguments...>" >&2; exit 2; }
d=$(printf '%s' "$1" | tr '\\' '/'); shift
[ -f "$d/.orchestrator.json" ] || { echo "orca.sh: not an orchestrator folder: $d" >&2; exit 2; }
full=0; [ "$1" = --full ] && { full=1; shift; }

args=("$@"); json=0
for a in "${args[@]}"; do [ "$a" = --json ] && json=1; done
[ "$json" = 1 ] || args+=(--json)

for a in "$@"; do
  case "$a" in -*) break ;; check|worker-read|worker-show|worker-list|read|list|show|inbox|status|get) full=1 ;; esac
done

tmpd="${TMPDIR:-/tmp}/orca-answers"; mkdir -p "$tmpd"
find "$tmpd" -type f -mmin +1440 -delete 2>/dev/null   # answers are kept for one day
last=$(mktemp "$tmpd/answer-XXXXXX.json")   # one file per call: parallel calls never overwrite each other
err=$(mktemp "$tmpd/stderr-XXXXXX.txt")
MSYS_NO_PATHCONV=1 orca "${args[@]}" > "$last" 2> "$err"; rc=$?
out=$(cat "$last")
errs=$(grep -v 'crashpad' "$err")   # a harmless Windows crash-reporter notice
rm -f "$err"

fields=$(printf '%s' "$out" | tr -d '\n' \
  | grep -o -E '"(ok|id|dispatchId|dispatch|taskId|task|terminal|handle|state|status|stopReason|outcome|delivery|messageId|worktree|branch|automationId|code|message)"[[:space:]]*:[[:space:]]*("([^"\\]|\\.){0,160}"|true|false|null|[0-9]+)' \
  | sed -E 's/"([^"]+)"[[:space:]]*:[[:space:]]*/\1=/' | head -14 | tr '\n' ' ' | sed 's/ $//')
[ -n "$fields" ] || fields="exit=$rc $(printf '%s %s' "$out" "$errs" | tr '\n' ' ' | cut -c1-200)"

if grep -q -E '"debug"[[:space:]]*:[[:space:]]*true' "$d/.orchestrator.json" 2>/dev/null; then
  bash "$here/record.sh" debug "$d" "orca $*" "$fields" || true
fi

[ "$rc" != 0 ] && [ -n "$errs" ] && printf '%s\n' "$errs" >&2
if [ "$full" = 1 ]; then printf '%s\n' "$out"
else printf '%s\n(whole answer: %s)\n' "$fields" "$last"; fi
exit $rc
