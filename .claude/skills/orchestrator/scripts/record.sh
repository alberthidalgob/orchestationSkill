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
#   record.sh session conversation <folder> <handle> <provider conversation ID>
#   record.sh session rebind <folder> <handle> <new terminal> [<orca_session_id:...> [<pane>]]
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
#
# Failures and recovery:
# - Every write, append and rename is checked. A record that cannot be written exits nonzero; in a
#   flush it stays queued with its body, and the summary counts it as still queued. A failed commit
#   is reported, the records stay written, and it is not fatal.
# - The lock is scripts/lock.sh (take/drop) on state/.record.lock, with ORCHESTRATOR_LOCK_TIMEOUT
#   (default 30 s); a held lock exits 1 naming the holding pid.
# - A flush commits only the files it touched, from a list read with a portable loop (no mapfile).
#   If that list is empty or unreadable it commits nothing and says so; only `record.sh commit`
#   with no files means "commit the whole folder".
# - A flush killed half way replays without duplicates. Every queued record has a stable id (D-NNN
#   for a decision, qNNN-... for the rest). Before a record runs, the flush leaves
#   state/pending-records.d/<id>.maybe; while it exists (killed or failed run) the replay runs with
#   RECORD_RESUME=1 and each append first checks whether that exact output is already there (a
#   decision by its "### D-NNN" header and its index line, the rest by the exact line). Chosen over
#   per-output progress files because an append and its marker cannot be made atomic, while the
#   content check is exact for the one record that may be half written, and only for it, so two
#   genuinely equal rows are never merged. Old rows with id "-" are checked the same way, only
#   for the row after the .done count.
# - RECORD_STOP_AT=<point> (tests only) kills the process, and its flush, at that point:
#   decision-body, session-open, flush-row.

export PATH="/usr/bin:/bin:$PATH"
lock_sh="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lock.sh"

die() { echo "record.sh: $*" >&2; exit 2; }
stop_at() { [ "${RECORD_STOP_AT:-}" = "$1" ] || return 0; [ -n "${RECORD_FLUSH_PID:-}" ] && kill -9 "$RECORD_FLUSH_PID" 2>/dev/null; kill -9 $$; }
app() { # app <file> <line>: append one line, checked; in a resumed replay, not if it is already there
  if [ "${RECORD_RESUME:-}" = 1 ] && grep -qxF -- "$2" "$1" 2>/dev/null; then return 0; fi
  printf '%s\n' "$2" >> "$1" || die "cannot write $1"
}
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
git_retry() { # git_retry <git args>: 0 ok; 1 failed; 2 .git/index.lock still there after 5 tries (1 s apart)
  local i err
  for i in 1 2 3 4 5; do
    err=$(git "$@" 2>&1 >/dev/null) && return 0
    case "$err" in *index.lock*) [ "$i" -lt 5 ] && sleep 1 ;; *) return 1 ;; esac
  done
  return 2
}
save() { # save <folder> <message> [<file>...]: commit only those files (paths in the folder), or
  # everything when none is given (record.sh commit); quiet; a failed commit is reported, not fatal
  if [ "$commit" != 1 ]; then   # a flush's replay: note the files, the flush commits them
    [ -n "${RECORD_TOUCHED:-}" ] && [ $# -gt 2 ] && printf '%s\n' "${@:3}" >> "$RECORD_TOUCHED"
    return 0
  fi
  local d=$1 m=$2 rc=0; shift 2
  git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || return 0
  if [ $# -eq 0 ]; then
    git_retry -C "$d" add -A -- . ':(exclude)state/.record.lock' ':(exclude)state/.record.lock.stale.*' ':(exclude)state/.record.lock.dead.*' ':(exclude)state/pending-records.flushing.*' || rc=$?
    if [ "$rc" = 0 ]; then
      git -C "$d" diff --cached --quiet 2>/dev/null && return 0
      git_retry -C "$d" commit -q -m "$m" || rc=$?
    fi
  else
    git_retry -C "$d" add -- "$@" || rc=$?
    if [ "$rc" = 0 ]; then
      git -C "$d" diff --cached --quiet -- "$@" 2>/dev/null && return 0
      git_retry -C "$d" commit -q -m "$m" -- "$@" || rc=$?
    fi
  fi
  [ "$rc" = 2 ] && { echo "record.sh: git index.lock in $d still present after 5 tries (another git is running, or a crashed one left it): records are written but not committed" >&2; exit 1; }
  [ "$rc" = 0 ] || echo "record.sh: commit failed in $d" >&2
  return 0
}

# The record lock is scripts/lock.sh on state/.record.lock (owner-checked, stale owners reclaimed
# safely). A live holder is waited for up to ORCHESTRATOR_LOCK_TIMEOUT seconds (default 30), then
# lock.sh exits 1 naming its pid.
lock_dir=
lock_release() { [ -n "$lock_dir" ] && bash "$lock_sh" drop "$lock_dir" --pid $$ >/dev/null 2>&1; lock_dir=; return 0; }
lock_acquire() { # lock_acquire <folder>
  local lk="$1/state/.record.lock" t=${ORCHESTRATOR_LOCK_TIMEOUT:-30} rc=0
  case "$t" in ''|*[!0-9]*) t=30 ;; esac
  mkdir -p "$1/state" || die "cannot create $1/state"
  bash "$lock_sh" take "$lk" "$t" --pid $$ || rc=$?
  [ "$rc" = 0 ] || exit "$rc"
  lock_dir=$lk
}
trap lock_release EXIT

next_id() { # the next D-NNN of a folder, counting the decisions still queued
  # Only entry headers count: a citation such as super/D-015 in a text is not this folder's number.
  local last
  last=$( { grep -h '^- D-[0-9]' "$1/reports/decisions.md"; grep -h '^### D-[0-9]' "$1"/reports/tasks/*/decisions.md
    cut -f2 "$1/state/pending-records" "$1"/state/pending-records.flushing.[0-9]*; } 2>/dev/null \
    | grep -o '^\(- \|### \)\?D-[0-9][0-9]*' | grep -o 'D-[0-9]*' | sed 's/D-0*//' | sort -n | tail -1)
  printf 'D-%03d' $(( ${last:-0} + 1 ))
}

flush_all() { # flush_all <folder>: replay stranded .flushing.<dead pid> files, then the queue; 1 if a row failed
  local d=$1 q="$1/state/pending-records" w p work touched ok=0 bad=0 skipped=0 idx done_n at id c args body err files f
  local mk="$1/state/pending-records.d" resume stranded rowok
  local -a works=()
  for w in "$q".flushing.*; do   # a flush killed half way leaves its rows here: replay them first
    p=${w##*.flushing.}
    case "$p" in ''|*[!0-9]*) continue ;; esac
    [ "$p" = "$$" ] && continue
    kill -0 "$p" 2>/dev/null && continue
    works+=("$w")
  done
  if [ -s "$q" ]; then work="$q.flushing.$$"; mv "$q" "$work" || die "cannot take $q"; works+=("$work"); fi
  [ ${#works[@]} -gt 0 ] || { echo "record.sh: nothing queued"; return 0; }
  touched="$q.flushing.$$.files"; : > "$touched" || die "cannot write $touched"
  export RECORD_FLUSH_PID=$$
  for work in "${works[@]}"; do
    stranded=1; [ "$work" = "$q.flushing.$$" ] && stranded=0
    [ -f "$work.files" ] && [ "$work.files" != "$touched" ] && cat "$work.files" >> "$touched"
    done_n=0; [ -f "$work.done" ] && done_n=$(tr -dc '0-9' < "$work.done"); done_n=${done_n:-0}
    idx=0
    while IFS=$'\t' read -r at id c args; do
      idx=$((idx + 1)); [ "$idx" -le "$done_n" ] && continue   # already written by the killed flush
      [ -n "$c" ] || continue
      eval "set -- $args"
      body=/dev/null; [ "$c" = decision ] && [ "$id" != - ] && body="$mk/$id.body"
      # a row that may be half written (a leftover .maybe: killed or failed run) is replayed with
      # a check before each append; a legacy row without an id only when it is the one after .done
      resume=0; rowok=0
      [ "$id" != - ] && [ -e "$mk/$id.maybe" ] && resume=1
      [ "$id" = - ] && [ "$stranded" = 1 ] && [ "$idx" -eq $((done_n + 1)) ] && resume=1
      if [ "$c" = decision ] && [ "$id" != - ] && grep -qs "^- $id · " "$d/reports/decisions.md" \
         && grep -qs "^### $id · " "$d/reports/tasks/$2/decisions.md"; then
        skipped=$((skipped + 1)); rowok=1; rm -f "$body"   # written before the kill: do not write it twice
        printf '%s\n' reports/decisions.md "reports/tasks/$2/decisions.md" >> "$touched"
      elif [ "$id" != - ] && ! { mkdir -p "$mk" && : > "$mk/$id.maybe"; } 2>/dev/null; then
        bad=$((bad + 1)); printf '%s\t%s\t%s\t%s\n' "$at" "$id" "$c" "$args" >> "$q" || die "cannot requeue $c $args"
        echo "record.sh: not written, still queued: $c $args: cannot write $mk/$id.maybe" >&2
      elif err=$(RECORD_AT="$at" RECORD_ID=$([ "$c" = decision ] && [ "$id" != - ] && echo "$id") RECORD_RESUME=$resume \
               RECORD_TOUCHED="$touched" bash "$0" --no-commit "$c" "$@" < "$body" 2>&1 >/dev/null); then
        ok=$((ok + 1)); rowok=1; [ "$body" != /dev/null ] && rm -f "$body"
      else
        bad=$((bad + 1)); printf '%s\t%s\t%s\t%s\n' "$at" "$id" "$c" "$args" >> "$q" || die "cannot requeue $c $args"
        echo "record.sh: not written, still queued: $c $args: $err" >&2
      fi
      stop_at flush-row
      echo "$idx" > "$work.done" || die "cannot write $work.done"
      [ "$id" != - ] && [ "$rowok" = 1 ] && rm -f "$mk/$id.maybe"   # only now: until .done is written a replay must still check
    done < "$work"
    rm -f "$work" "$work.done"; [ "$work.files" = "$touched" ] || rm -f "$work.files"
  done
  rmdir "$mk" 2>/dev/null
  # Include tracked queue files removed by the flush. A recreated queue with failed rows stays out.
  while IFS= read -r -d '' f; do
    printf '%s\n' "$f" >> "$touched"
  done < <(git -C "$d" ls-files --deleted -z -- state/pending-records state/pending-records.d 2>/dev/null)
  local nocommit=0
  if [ $((ok + skipped)) -gt 0 ] || [ -s "$touched" ]; then
    files=()
    while IFS= read -r f; do f=${f%$'\r'}; [ -n "$f" ] && files+=("$f"); done < <(sort -u "$touched" 2>/dev/null)
    if [ ${#files[@]} -gt 0 ]; then
      save "$d" "records: $((ok + skipped)) flushed" "${files[@]}"
    else   # never fall back to committing the whole folder
      echo "record.sh: the list of files this flush touched is empty or unreadable: records are written, nothing was committed" >&2
      nocommit=1
    fi
  fi
  rm -f "$touched"
  echo "record.sh: $ok record(s) written in one commit${bad:+, $bad still queued}" | sed 's/, 0 still queued//'
  [ "$bad" = 0 ] && [ "$nocommit" = 0 ]
}

# Check decision input before taking the lock or flushing earlier records.
if [ "$cmd" = decision ]; then
  [ $# -eq 5 ] || die "usage: record.sh decision <folder> <task ID> \"<title>\" \"<decided by>\" <yes|no>  (body on stdin)"
  case "$5" in yes|no) ;; *) die "correction must be yes or no, not '$5'" ;; esac
  taskid "$2"
  [ -t 0 ] && die "write the decision's fields on stdin (Context, Proposed, User chose, Decision, Reason...)"
  body=$(tr -d '\r') || die "cannot read decision body"
  [[ "$body" == *[![:space:]]* ]] || die "empty decision body"
  printf '%s\n' "$body" | grep -q '^- Correction:' && die "do not put '- Correction:' in the body: it comes from the argument"
fi

# Everything that writes runs inside the lock; the flush's own replays (RECORD_LOCK_HELD) run
# inside their parent's. A direct write flushes the queue first, so rows land in order.
lfa=
case "$cmd" in
  debug|decision|task|commit|flush) lfa=${1:-} ;;
  session) lfa=${2:-} ;;
esac
if [ -n "$lfa" ] && [ -z "${RECORD_LOCK_HELD:-}" ]; then
  lock_acquire "$(folder "$lfa")"
  export RECORD_LOCK_HELD=1
  if [ "$queue" = 0 ]; then
    case "$cmd" in debug|decision|task|session)
      ld=$(folder "$lfa")
      if [ -s "$ld/state/pending-records" ] || compgen -G "$ld/state/pending-records.flushing.*" >/dev/null; then
        flush_all "$ld" >&2 || true
      fi ;;
    esac
  fi
fi

if [ "$queue" = 1 ]; then
  case "$cmd" in
    debug|decision|task) fa=${1:-} ;;
    session) fa=${2:-} ;;
    *) die "--queue takes debug, decision, task or session, not '$cmd'" ;;
  esac
  d=$(folder "$fa"); mkdir -p "$d/state" || die "cannot create $d/state"
  q="$d/state/pending-records"; id="q$(date +%s)-$$-$RANDOM"   # every row has a stable id
  if [ "$cmd" = decision ]; then
    id=$(next_id "$d"); mkdir -p "$d/state/pending-records.d" || die "cannot create $d/state/pending-records.d"
    printf '%s\n' "$body" > "$d/state/pending-records.d/$id.body" || die "cannot write the decision body"
  fi
  case "$cmd" in task) [ -n "${2:-}" ] && taskid "$2" ;; esac
  printf '%s\t%s\t%s\t' "$(now)" "$id" "$cmd" >> "$q" || die "cannot write $q"
  printf '%q ' "$@" >> "$q" || die "cannot write $q"
  echo >> "$q" || die "cannot write $q"
  [ "$cmd" = decision ] && echo "$id"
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
    d=$(folder "$1"); flush_all "$d" || exit 1
    ;;

  debug)
    [ $# -eq 3 ] || die "usage: record.sh debug <folder> \"<command>\" \"<answer fields>\""
    d=$(folder "$1"); mkdir -p "$d/reports" || die "cannot create $d/reports"
    app "$d/reports/debug.log" "$(now) · $2 · $3"
    save "$d" "debug: $(printf '%s' "$2" | cut -c1-60)" reports/debug.log
    ;;

  decision)
    d=$(folder "$1"); task=$2; title=$3; by=$4; corr=$5
    # Only entry headers count: a citation such as super/D-015 in a text is not this folder's number.
    id=${RECORD_ID:-$(next_id "$d")}
    t=$(now)
    mkdir -p "$d/reports/tasks/$task" || die "cannot create $d/reports/tasks/$task"
    [ -f "$d/reports/decisions.md" ] || printf '# Decisions\n\n' > "$d/reports/decisions.md" || die "cannot write $d/reports/decisions.md"
    tf="$d/reports/tasks/$task/decisions.md"
    # Two outputs, each written once: in a resumed replay the task body is skipped when its header
    # is there, and the index line when it is there.
    if ! { [ "${RECORD_RESUME:-}" = 1 ] && grep -qs "^### $id · " "$tf"; }; then
      {
        [ -s "$tf" ] && echo
        printf '### %s · %s · %s\n' "$id" "$t" "$title"
        printf -- '- Decided by: %s\n' "$by"
        printf -- '- Correction: %s\n' "$corr"
        printf '%s\n' "$body"
      } >> "$tf" || die "cannot write $tf"
    fi
    stop_at decision-body
    line="- $id · $t · $task · $title · $by"
    [ "$corr" = yes ] && line="$line · correction"
    app "$d/reports/decisions.md" "$line"
    save "$d" "$task: $id $title" reports/decisions.md "reports/tasks/$task/decisions.md"
    echo "$id"
    ;;

  task)
    [ $# -eq 3 ] || [ $# -eq 5 ] || die "usage: record.sh task <folder> <task ID> \"<status>\" [\"<title>\" \"<projects>\"]"
    d=$(folder "$1"); task=$2; status=$(cell "$3"); taskid "$task"
    f="$d/state/tasks.md"; mkdir -p "$d/state" "$d/reports" || die "cannot create $d/state or $d/reports"
    [ -f "$f" ] || printf '# Open tasks\n\n| ID | Title | Projects | Status |\n|----|-------|----------|--------|\n' > "$f" || die "cannot write $f"
    [ -f "$d/reports/index.md" ] || printf '# Task history\n\n' > "$d/reports/index.md" || die "cannot write $d/reports/index.md"
    has=$(awk -F'|' -v id="$task" '{ c = $2; gsub(/^ +| +$/, "", c) } c == id { n++ } END { print n + 0 }' "$f")
    case "$status" in closed*|cancelled*) gone=1 ;; *) gone=0 ;; esac
    if [ "$has" = 0 ] && [ "$gone" = 0 ]; then
      [ $# -eq 5 ] || die "task $task is not in state/tasks.md: give its title and projects to add it"
      app "$f" "| $task | $(cell "$4") | $(cell "$5") | $status |"
    else
      tmp="$f.tmp.$$"
      awk -F'|' -v OFS='|' -v id="$task" -v st=" $status " -v gone="$gone" '
        { c = $2; gsub(/^ +| +$/, "", c) }
        c == id { if (gone == 1) next; $5 = st }
        { print }' "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; die "cannot update $f"; }
    fi
    app "$d/reports/index.md" "- $(now) · $task · $status"
    files=(state/tasks.md reports/index.md)
    if [ "$gone" = 1 ] && grep -Eq '"level"[[:space:]]*:[[:space:]]*"super"' "$d/.orchestrator.json"; then
      closed_items=$(bash "${lock_sh%/*}/pile.sh" close-task "$d" "$task") || die "cannot close pile items for $task"
      if [ -n "$closed_items" ]; then
        printf '%s\n' "$closed_items"
        files+=(reports/pile-log.md)
      fi
    fi
    save "$d" "$task: $status" "${files[@]}"
    ;;

  session)
    sub=${1:-}; shift
    f_rows() { # $1 folder: make sure state/sessions.md exists
      mkdir -p "$1/state" "$1/reports" || die "cannot create $1/state or $1/reports"
      [ -f "$1/state/sessions.md" ] || printf '# Open sessions\n\n| Handle | Orca task | Project | Worktree | Role | Agent | Status | Since |\n|--------|-----------|---------|----------|------|-------|--------|-------|\n' > "$1/state/sessions.md" || die "cannot write $1/state/sessions.md"
    }
    case "$sub" in
      open)
        [ $# -ge 8 ] && [ $# -le 9 ] || die "usage: record.sh session open <folder> <task ID> <handle> <orca task> <project> <worktree> <role> \"<agent · tier · model · effort>\" [\"<transcript>\"]"
        d=$(folder "$1"); task=$2; taskid "$task"; f_rows "$d"; t=$(now)
        app "$d/state/sessions.md" "| $(cell "$3") | $(cell "$4") | $(cell "$5") | $(cell "$6") | $(cell "$7") | $(cell "$8") | active | $t |"
        stop_at session-open
        app "$d/reports/sessions-log.md" "- $t · opened · $3 · $task · $7 · $8 · $6 · transcript: ${9:-in the history of the agent at $6}"
        save "$d" "$task: session $3 opened ($7)" state/sessions.md reports/sessions-log.md
        ;;
      set|close|conversation|rebind)
        if [ "$sub" = rebind ]; then
          [ $# -ge 3 ] && [ $# -le 5 ] || die "usage: record.sh session rebind <folder> <handle> <new terminal> [<orca_session_id:...> [<pane>]]"
          [[ "$3" =~ ^term_[A-Za-z0-9_.-]+$ ]] || die "bad terminal: $3"
          [[ -z "${4:-}" || "$4" =~ ^orca_session_id:[A-Za-z0-9_.-]+$ ]] || die "bad session ID: $4"
        else
          [ $# -eq 3 ] || die "usage: record.sh session $sub <folder> <handle> <value>"
        fi
        if [ "$sub" = conversation ]; then
          [[ "$3" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ && "$3" != pending ]] || die "bad conversation ID: $3"
        fi
        # A finished session leaves the open list: "set done…" is a close (seen: 40 done rows
        # kept in a sub's state/sessions.md, reloaded every session). "idle: …" stays.
        [ "$sub" = set ] && printf '%s' "$3" | grep -q -i -E '^(done|stopped|failed|abandoned|closed)([^[:alnum:]]|$)' && sub=close
        d=$(folder "$1"); h=$2; f_rows "$d"; f="$d/state/sessions.md"
        n=$(awk -F'|' -v h="$h" '{ c = $2; gsub(/^ +| +$/, "", c); split(c, w, " ") } w[1] == h { n++ } END { print n + 0 }' "$f")
        [ "$n" = 0 ] && [ "$sub" != close ] && die "no session $h in state/sessions.md"
        tmp="$f.tmp.$$"
        awk -F'|' -v OFS='|' -v h="$h" -v val="$(cell "$3")" -v action="$sub" \
          -v session="${4:-$3}" -v pane="$(cell "${5:-}")" '
          { c = $2; gsub(/^ +| +$/, "", c); split(c, w, " ") }
          w[1] == h {
            if (action == "close") next
            if (action == "set") $8 = " " val " "
            if (action == "conversation") {
              if (!sub(/ · conversation=[^ ]+/, " · conversation=" val, $7)) {
                sub(/ +$/, "", $7)
                $7 = $7 " · conversation=" val " "
              }
            }
            if (action == "rebind") {
              $2 = " " session " "
              sub(/ · terminal=[^ ]+/, "", $7)
              sub(/ · pane=[^ ]+/, "", $7)
              sub(/ +$/, "", $7)
              $7 = $7 " · terminal=" val (pane != "" ? " · pane=" pane : "") " "
            }
          }
          { print }' "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; die "cannot update $f"; }
        if [ "$sub" = close ]; then
          app "$d/reports/sessions-log.md" "- $(now) · closed · $h · $3"
          save "$d" "session $h closed: $(printf '%s' "$3" | cut -c1-50)" state/sessions.md reports/sessions-log.md
        else
          save "$d" "session $h: $(printf '%s' "$3" | cut -c1-50)" state/sessions.md
        fi
        ;;
      *) die "usage: record.sh session open|set|close|conversation|rebind ..." ;;
    esac
    ;;

  commit)
    [ $# -eq 2 ] || die "usage: record.sh commit <folder> \"<message>\""
    d=$(folder "$1"); commit=1; save "$d" "$2"
    ;;

  *) die "unknown command: $cmd" ;;
esac
