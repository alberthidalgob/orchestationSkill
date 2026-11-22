#!/usr/bin/env bash
# record.sh: write an orchestrator's records in one call each: the clock's time, UTF-8, the
# right file and format, and the commit (references/reports.md, "Records").
#
#   record.sh now                                             the time to write: YYYY-MM-DD HH:MM
#   record.sh debug <folder> "<command>" "<answer fields>"    one line in reports/debug.log
#   record.sh decision <folder> <task ID> "<title>" "<decided by>" <correction: yes|no>
#                                                             body on stdin (Context, Proposed,
#                                                             User chose, Decision, Reason...)
#   record.sh task <folder> <task ID> "<status>" ["<title>" "<projects>"]
#                                                             a task's status: its line in
#                                                             reports/index.md and its row in
#                                                             state/tasks.md (new with title and
#                                                             projects; removed when the status
#                                                             starts with closed or cancelled)
#   record.sh session open <folder> <task ID> <handle> <orca task> <project> <worktree> <role> "<agent · tier · model · effort>" ["<transcript>"]
#   record.sh session set <folder> <handle> "<status>"   (a status "done…", "stopped…", "failed…" closes it)
#   record.sh session close <folder> <handle> "<reason>"
#                                                             state/sessions.md (row added,
#                                                             updated, removed) and
#                                                             reports/sessions-log.md
#   record.sh commit <folder> "<message>"                     commit everything in the folder
#
# Every command that writes also commits the files it wrote (only those), so the bookkeeping of one
# event is one call. --no-commit as the first argument skips it, for a burst of records that
# ends with record.sh commit. A decision prints its D-NNN. Times always come from the clock,
# never typed by hand (SI-011). Text is never used as a printf format, so a Windows path or a %
# is written as it is; a | in a table cell becomes /.
# Only bash, date, git, grep, sed, awk, sort, tail.

export PATH="/usr/bin:/bin:$PATH"

die() { echo "record.sh: $*" >&2; exit 2; }
now() { date '+%Y-%m-%d %H:%M'; }

commit=1
[ "${1:-}" = --no-commit ] && { commit=0; shift; }
cmd=${1:-}; [ -n "$cmd" ] || die "usage: see the head of record.sh (now | debug | decision | task | session | commit)"
shift

folder() {
  local d; d=$(printf '%s' "$1" | tr '\\' '/')
  [ -f "$d/.orchestrator.json" ] || die "not an orchestrator folder: $1"
  printf '%s' "$d"
}
cell() { printf '%s' "$1" | tr '|\r\n' '/  '; }
taskid() { case "$1" in ''|*/*|*\\*|*' '*) die "bad task ID: '$1'" ;; esac; }
save() { # save <folder> <message> [<file>...]: commit only those files (paths in the folder), or
  # everything when none is given (record.sh commit); quiet; a failed commit is reported, not fatal
  [ "$commit" = 1 ] || return 0
  local d=$1 m=$2; shift 2
  git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || return 0
  if [ $# -eq 0 ]; then
    git -C "$d" add -A >/dev/null 2>&1
    git -C "$d" diff --cached --quiet 2>/dev/null && return 0
    git -C "$d" commit -q -m "$m" >/dev/null 2>&1 || echo "record.sh: commit failed in $d" >&2
  else
    git -C "$d" add -- "$@" >/dev/null 2>&1
    git -C "$d" diff --cached --quiet -- "$@" 2>/dev/null && return 0
    git -C "$d" commit -q -m "$m" -- "$@" >/dev/null 2>&1 || echo "record.sh: commit failed in $d" >&2
  fi
}

case "$cmd" in
  now) now ;;

  debug)
    [ $# -eq 3 ] || die "usage: record.sh debug <folder> \"<command>\" \"<answer fields>\""
    d=$(folder "$1"); mkdir -p "$d/reports"
    printf '%s · %s · %s\n' "$(now)" "$2" "$3" >> "$d/reports/debug.log"
    save "$d" "debug: $(printf '%s' "$2" | cut -c1-60)" reports/debug.log
    ;;

  decision)
    [ $# -eq 5 ] || die "usage: record.sh decision <folder> <task ID> \"<title>\" \"<decided by>\" <yes|no>  (body on stdin)"
    d=$(folder "$1"); task=$2; title=$3; by=$4; corr=$5
    case "$corr" in yes|no) ;; *) die "correction must be yes or no, not '$corr'" ;; esac
    taskid "$task"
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
    save "$d" "$task: $id $title" reports/decisions.md "reports/tasks/$task/decisions.md"
    echo "$id"
    ;;

  task)
    [ $# -eq 3 ] || [ $# -eq 5 ] || die "usage: record.sh task <folder> <task ID> \"<status>\" [\"<title>\" \"<projects>\"]"
    d=$(folder "$1"); task=$2; status=$(cell "$3"); taskid "$task"
    f="$d/state/tasks.md"; mkdir -p "$d/state" "$d/reports"
    [ -f "$f" ] || printf '# Open tasks\n\n| ID | Title | Projects | Status |\n|----|-------|----------|--------|\n' > "$f"
    [ -f "$d/reports/index.md" ] || printf '# Task history\n\n' > "$d/reports/index.md"
    has=$(awk -F'|' -v id="$task" '{ c = $2; gsub(/^ +| +$/, "", c) } c == id { n++ } END { print n + 0 }' "$f")
    case "$status" in closed*|cancelled*) gone=1 ;; *) gone=0 ;; esac
    if [ "$has" = 0 ] && [ "$gone" = 0 ]; then
      [ $# -eq 5 ] || die "task $task is not in state/tasks.md: give its title and projects to add it"
      printf '| %s | %s | %s | %s |\n' "$task" "$(cell "$4")" "$(cell "$5")" "$status" >> "$f"
    else
      tmp="$f.tmp.$$"
      awk -F'|' -v OFS='|' -v id="$task" -v st=" $status " -v gone="$gone" '
        { c = $2; gsub(/^ +| +$/, "", c) }
        c == id { if (gone == 1) next; $5 = st }
        { print }' "$f" > "$tmp" && mv "$tmp" "$f"
    fi
    printf -- '- %s · %s · %s\n' "$(now)" "$task" "$status" >> "$d/reports/index.md"
    save "$d" "$task: $status" state/tasks.md reports/index.md
    ;;

  session)
    sub=${1:-}; shift
    f_rows() { # $1 folder: make sure state/sessions.md exists
      mkdir -p "$1/state" "$1/reports"
      [ -f "$1/state/sessions.md" ] || printf '# Open sessions\n\n| Handle | Orca task | Project | Worktree | Role | Agent | Status | Since |\n|--------|-----------|---------|----------|------|-------|--------|-------|\n' > "$1/state/sessions.md"
    }
    case "$sub" in
      open)
        [ $# -ge 8 ] && [ $# -le 9 ] || die "usage: record.sh session open <folder> <task ID> <handle> <orca task> <project> <worktree> <role> \"<agent · tier · model · effort>\" [\"<transcript>\"]"
        d=$(folder "$1"); task=$2; taskid "$task"; f_rows "$d"; t=$(now)
        printf '| %s | %s | %s | %s | %s | %s | active | %s |\n' "$(cell "$3")" "$(cell "$4")" "$(cell "$5")" "$(cell "$6")" "$(cell "$7")" "$(cell "$8")" "$t" >> "$d/state/sessions.md"
        printf -- '- %s · opened · %s · %s · %s · %s · %s · transcript: %s\n' "$t" "$3" "$task" "$7" "$8" "$6" "${9:-in the history of the agent at $6}" >> "$d/reports/sessions-log.md"
        save "$d" "$task: session $3 opened ($7)" state/sessions.md reports/sessions-log.md
        ;;
      set|close)
        [ $# -eq 3 ] || die "usage: record.sh session $sub <folder> <handle> \"<status or reason>\""
        # A finished session leaves the open list: "set done…" is a close (seen: 40 done rows
        # kept in a sub's state/sessions.md, reloaded every session). "idle: …" stays.
        [ "$sub" = set ] && printf '%s' "$3" | grep -q -i -E '^(done|stopped|failed|abandoned|closed)([^[:alnum:]]|$)' && sub=close
        d=$(folder "$1"); h=$2; f_rows "$d"; f="$d/state/sessions.md"
        n=$(awk -F'|' -v h="$h" '{ c = $2; gsub(/^ +| +$/, "", c); split(c, w, " ") } w[1] == h { n++ } END { print n + 0 }' "$f")
        [ "$n" = 0 ] && [ "$sub" = set ] && die "no session $h in state/sessions.md"
        tmp="$f.tmp.$$"
        awk -F'|' -v OFS='|' -v h="$h" -v st=" $(cell "$3") " -v rm="$([ "$sub" = close ] && echo 1)" '
          { c = $2; gsub(/^ +| +$/, "", c); split(c, w, " ") }
          w[1] == h { if (rm == 1) next; $8 = st }
          { print }' "$f" > "$tmp" && mv "$tmp" "$f"
        if [ "$sub" = close ]; then
          printf -- '- %s · closed · %s · %s\n' "$(now)" "$h" "$3" >> "$d/reports/sessions-log.md"
          save "$d" "session $h closed: $(printf '%s' "$3" | cut -c1-50)" state/sessions.md reports/sessions-log.md
        else
          save "$d" "session $h: $(printf '%s' "$3" | cut -c1-50)" state/sessions.md
        fi
        ;;
      *) die "usage: record.sh session open|set|close ..." ;;
    esac
    ;;

  commit)
    [ $# -eq 2 ] || die "usage: record.sh commit <folder> \"<message>\""
    d=$(folder "$1"); commit=1; save "$d" "$2"
    ;;

  *) die "unknown command: $cmd" ;;
esac
