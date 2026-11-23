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
#   record.sh --queue <debug|decision|task|session> ...       the same record, queued: one line in
#                                                             state/pending-records, nothing else
#                                                             written or committed yet (a decision
#                                                             still prints its D-NNN, to cite now)
#   record.sh flush <folder>                                  write every queued record where it
#                                                             belongs, with its queue time, in one
#                                                             commit; a record that fails stays
#                                                             queued and is shown (exit 1)
#   record.sh pending <folder>                                how many records are queued
#
# During a task, queue the records (one cheap line each, and the file survives a crash) and flush
# once at the task's end, before /compact (references/context.md, "Resetting yourself"). Claude
# Code's PreCompact hook (scripts/precompact.sh) flushes too, so a compact never strands one.
#
# Every command that writes also commits the files it wrote (only those), so the bookkeeping of one
# event is one call. --no-commit as the first argument skips it, for a burst of records that
# ends with record.sh commit. A decision prints its D-NNN. Times always come from the clock,
# never typed by hand (SI-011). Text is never used as a printf format, so a Windows path or a %
# is written as it is; a | in a table cell becomes /.
# Only bash, date, git, grep, sed, awk, sort, tail.

export PATH="/usr/bin:/bin:$PATH"

die() { echo "record.sh: $*" >&2; exit 2; }
now() { if [ -n "${RECORD_AT:-}" ]; then printf '%s\n' "$RECORD_AT"; else date '+%Y-%m-%d %H:%M'; fi; }

commit=1; queue=0
case "${1:-}" in --no-commit) commit=0; shift ;; --queue) queue=1; shift ;; esac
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
  if [ "$commit" != 1 ]; then   # a flush's replay: note the files, the flush commits them
    [ -n "${RECORD_TOUCHED:-}" ] && [ $# -gt 2 ] && printf '%s\n' "${@:3}" >> "$RECORD_TOUCHED"
    return 0
  fi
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

next_id() { # the next D-NNN of a folder, counting the decisions still queued
  # Only entry headers count: a citation such as super/D-015 in a text is not this folder's number.
  local last
  last=$( { grep -h '^- D-[0-9]' "$1/reports/decisions.md"; grep -h '^### D-[0-9]' "$1"/reports/tasks/*/decisions.md
    cut -f2 "$1/state/pending-records"; } 2>/dev/null \
    | grep -o '^\(- \|### \)\?D-[0-9][0-9]*' | grep -o 'D-[0-9]*' | sed 's/D-0*//' | sort -n | tail -1)
  printf 'D-%03d' $(( ${last:-0} + 1 ))
}

if [ "$queue" = 1 ]; then
  case "$cmd" in
    debug|decision|task) fa=${1:-} ;;
    session) fa=${2:-} ;;
    *) die "--queue takes debug, decision, task or session, not '$cmd'" ;;
  esac
  d=$(folder "$fa"); mkdir -p "$d/state"
  q="$d/state/pending-records"; id=-
  if [ "$cmd" = decision ]; then
    [ $# -eq 5 ] || die "usage: record.sh --queue decision <folder> <task ID> \"<title>\" \"<decided by>\" <yes|no>  (body on stdin)"
    case "$5" in yes|no) ;; *) die "correction must be yes or no, not '$5'" ;; esac
    taskid "$2"
    [ -t 0 ] && die "write the decision's fields on stdin (Context, Proposed, User chose, Decision, Reason...)"
    body=$(cat | tr -d '\r'); [ -n "$body" ] || die "empty decision body"
    printf '%s\n' "$body" | grep -q '^- Correction:' && die "do not put '- Correction:' in the body: it comes from the argument"
    id=$(next_id "$d"); mkdir -p "$d/state/pending-records.d"
    printf '%s\n' "$body" > "$d/state/pending-records.d/$id.body"
  fi
  case "$cmd" in task) [ -n "${2:-}" ] && taskid "$2" ;; esac
  printf '%s\t%s\t%s\t' "$(now)" "$id" "$cmd" >> "$q"
  printf '%q ' "$@" >> "$q"; echo >> "$q"
  [ "$id" != - ] && echo "$id"
  exit 0
fi

case "$cmd" in
  now) now ;;

  pending)
    [ $# -eq 1 ] || die "usage: record.sh pending <folder>"
    d=$(folder "$1"); n=0
    [ -s "$d/state/pending-records" ] && n=$(grep -c . "$d/state/pending-records")
    echo "$n"
    ;;

  flush)
    [ $# -eq 1 ] || die "usage: record.sh flush <folder>"
    d=$(folder "$1"); q="$d/state/pending-records"
    [ -s "$q" ] || { echo "record.sh: nothing queued"; exit 0; }
    work="$q.flushing.$$"; mv "$q" "$work" || die "cannot take $q"
    touched="$work.files"; : > "$touched"
    ok=0; bad=0
    while IFS=$'\t' read -r at id c args; do
      [ -n "$c" ] || continue
      eval "set -- $args"
      body=/dev/null; [ "$id" != - ] && body="$d/state/pending-records.d/$id.body"
      if err=$(RECORD_AT="$at" RECORD_ID=$([ "$id" != - ] && echo "$id") RECORD_TOUCHED="$touched" \
               bash "$0" --no-commit "$c" "$@" < "$body" 2>&1 >/dev/null); then
        ok=$((ok + 1)); [ "$id" != - ] && rm -f "$body"
      else
        bad=$((bad + 1)); printf '%s\t%s\t%s\t%s\n' "$at" "$id" "$c" "$args" >> "$q"
        echo "record.sh: not written, still queued: $c $args: $err" >&2
      fi
    done < "$work"
    rm -f "$work"; rmdir "$d/state/pending-records.d" 2>/dev/null
    if [ "$ok" -gt 0 ]; then
      mapfile -t files < <(sort -u "$touched")
      save "$d" "records: $ok flushed" "${files[@]}"
    fi
    rm -f "$touched"
    echo "record.sh: $ok record(s) written in one commit${bad:+, $bad still queued}" | sed 's/, 0 still queued//'
    [ "$bad" = 0 ] || exit 1
    ;;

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
    id=${RECORD_ID:-$(next_id "$d")}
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
