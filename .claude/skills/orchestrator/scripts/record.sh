#!/usr/bin/env bash
# record.sh: write an orchestrator's records with the clock's time, in UTF-8 (references/reports.md).
#
#   record.sh now                                          prints the time to write: YYYY-MM-DD HH:MM
#   record.sh debug <folder> "<command>" "<answer fields>" appends one line to reports/debug.log
#   record.sh decision <folder> <task ID> "<title>" "<decided by>" <correction: yes|no>
#                                                          body on stdin: the fields after "Decided by"
#                                                          (Context, Proposed, User chose, Decision...)
#
# A decision gets the next D-NNN of the folder, its entry in reports/tasks/<task>/decisions.md
# and its line in reports/decisions.md (with "· correction" when it is one), and the script
# prints its ID. It does not commit and does not write the signal of a correction: do both.
# Times always come from the clock here, never typed by hand (SI-011). Text is never used as
# a printf format, so a Windows path or a % in it is written as it is.
# Only bash, date, grep, sed, sort, tail.

export PATH="/usr/bin:/bin:$PATH"

die() { echo "record.sh: $*" >&2; exit 2; }
now() { date '+%Y-%m-%d %H:%M'; }

cmd=${1:-}; [ -n "$cmd" ] || die "usage: record.sh now | debug <folder> <command> <answer> | decision <folder> <task> <title> <by> <yes|no>"
shift

folder() {
  local d; d=$(printf '%s' "$1" | tr '\\' '/')
  [ -f "$d/.orchestrator.json" ] || die "not an orchestrator folder: $1"
  printf '%s' "$d"
}

case "$cmd" in
  now) now ;;

  debug)
    [ $# -eq 3 ] || die "usage: record.sh debug <folder> \"<command>\" \"<answer fields>\""
    d=$(folder "$1"); mkdir -p "$d/reports"
    printf '%s · %s · %s\n' "$(now)" "$2" "$3" >> "$d/reports/debug.log"
    ;;

  decision)
    [ $# -eq 5 ] || die "usage: record.sh decision <folder> <task ID> \"<title>\" \"<decided by>\" <yes|no>  (body on stdin)"
    d=$(folder "$1"); task=$2; title=$3; by=$4; corr=$5
    case "$corr" in yes|no) ;; *) die "correction must be yes or no, not '$corr'" ;; esac
    case "$task" in ''|*/*|*\\*|*' '*) die "bad task ID: '$task'" ;; esac
    [ -t 0 ] && die "write the decision's fields on stdin (Context, Proposed, User chose, Decision, Reason...)"
    body=$(cat | tr -d '\r')
    [ -n "$body" ] || die "empty decision body"
    printf '%s\n' "$body" | grep -q '^- Correction:' && die "do not put '- Correction:' in the body: it comes from the argument"
    # Only entry headers count: a citation such as super/D-015 in a text is not this folder's number.
    last=$( { grep -h '^- D-[0-9]' "$d/reports/decisions.md"; grep -h '^### D-[0-9]' "$d"/reports/tasks/*/decisions.md; } 2>/dev/null \
      | grep -o 'D-[0-9][0-9]*' | sed 's/D-0*//' | sort -n | tail -1)
    id=$(printf 'D-%03d' $(( ${last:-0} + 1 )))
    t=$(now)
    mkdir -p "$d/reports/tasks/$task"
    [ -f "$d/reports/decisions.md" ] || printf '# Decisions\n\n' > "$d/reports/decisions.md"
    {
      [ -s "$d/reports/tasks/$task/decisions.md" ] && echo
      printf '### %s · %s · %s\n' "$id" "$t" "$title"
      printf -- '- Decided by: %s\n' "$by"
      printf -- '- Correction: %s\n' "$corr"
      printf '%s\n' "$body"
    } >> "$d/reports/tasks/$task/decisions.md"
    line="- $id · $t · $task · $title · $by"
    [ "$corr" = yes ] && line="$line · correction"
    printf '%s\n' "$line" >> "$d/reports/decisions.md"
    echo "$id"
    ;;

  *) die "unknown command: $cmd" ;;
esac
