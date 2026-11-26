#!/usr/bin/env bash
# resume.sh: the automatic resume after a usage limit (references/usage-limits.md, "Resuming on its own").
#
#   resume.sh <workspace> [--provider P] <resume time, ISO> [<command>...]   queue, schedule
#   resume.sh <workspace> --run [P]                                          what the run does
#   resume.sh <workspace> [--provider P] --drop <command>...                 unqueue one command
#
# P is the agent whose limit stopped the work: claude (the default), codex or antigravity.
# Each provider has its own limit and its own reset, so each has its own queue and its own
# automation, at its own time, in state/resume/P.queue and state/resume/P.automation.
# <workspace> is the owning orchestrator's folder. A refused start queues the launch.sh command.
# A session stopped mid-work queues continuation.sh wake. An identical line is queued once.
# A later call keeps the existing automation unless it is gone or scheduled later than the
# requested time. If scheduling fails, the newly added line is rolled back.
#
# The automation runs in the owner's bot chat when .orchestrator.json names a bot. For a
# terminal owner it starts in the owner's workspace and can reuse that automation's own session.
# A terminal owner's tier without a model uses the agent's default.
# Bots use --runs-in chat --once --by. Workspace runs use a day-and-month cron trigger, which
# --run removes. --reuse-session reuses this automation's own session. A tier with a model
# instead gets a fresh session with --extra-agent-args, which Orca refuses with --reuse-session.
# There is no --precheck: Orca's shell may lack Git Bash and a skipped cron time recurs in a year.
# Orca's list confirms which automations exist. Failed removals go in state/resume/P.orphans
# for retry on the next call. The automation name carries a digest of the owner path, so equal folder
# names never collide; a legacy name without it is ours only by saved id or a prompt naming this
# folder. The create receipt's result.automation.id identifies the automation; the top-level
# id is the request id. The prompt makes the new session run only resume.sh <workspace> --run P,
# which is also printed by reload.sh ("Usage limit"). The command moves the automation to a near
# retry 5 minutes on, reruns queued commands in order, each leaving the queue as it finishes, so
# a run cut short resumes after its last finished line. The automation is removed once the queue
# is empty, or rearmed at the latest refusal if a command refuses on quota
# (exit 3 with the new time in $ORCHESTRATOR_RESUME_QUOTA, as launch.sh and continuation.sh do).
# An unconfirmed start goes to the reconciliation file, with a launch retry command when Orca
# gave an operation ID.
# Replay accepts only this skill's launch.sh and continuation.sh wake. A successful line is
# removed before the next runs. A quota refusal stays at the head with its new time. Other
# failures are counted in P.failures and move to P.dead on the third failure. A line marked
# "# resume-in-flight: " by an interrupted run goes to P.reconcile if it is a launch and is
# replayed if it is a wake. An interrupted worker-start without a receipt has neither a
# --retry-request ID nor a dispatch for worker-show. Kept lines with no quota time retry after
# 30, 60 or 120 minutes, then 4 hours, using P.backoff shared with launch.sh.
# Queue and replay locks use state/resume/.lock and P.run.lock respectively. During --run the
# command can return a new quota time through P.queue.quota without editing P.queue.
# Generated orchestrator gitignores exclude state/resume/, state/.launch.lock/,
# state/launches/ and state/continuation/.
# Legacy state/resume-queue*.sh and state/.resume-automation* migrate on the next call,
# routing command rows to the owner in each row or falling back to the super. An interrupted
# legacy batch migrates to P.queue.running and blocks replay until reconciled.
# --drop removes a queued command that is not in flight (continuation.sh done, or a wake run by
# hand), and the automation with it when the queue is left empty. Without --provider, --drop
# cleans every provider's queue (claude, codex and antigravity).
# --drop --task <id> | --task-title <title> removes every queued start of that task (launch.sh
# calls it after Orca accepts a start launched by hand). The replay also skips and drops a queued
# start whose task already has a dispatch in state/launches/, started in the same --terminal or
# --worktree, that Orca reports live and active; if that dispatch is live but its task completed
# or its state is not active, the line goes to P.reconcile instead.
# Prints "resume-at: <ISO time>" and "resume-automation: <id>" on success.
# When scheduling fails, it prints "reset-at: <ISO time> (not queued)" and exits 1.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: resume.sh <workspace> [--provider claude|codex|antigravity] <ISO time> [<command>...] | resume.sh <workspace> [--provider P] --drop <command>... | resume.sh <workspace> [--provider P] --drop --task <id> | --task-title <title> | resume.sh <workspace> --run [<provider>]" >&2; exit 2; }
[ $# -ge 2 ] || usage
absolute_folder() { CDPATH= cd -P -- "$1" && (pwd -W 2>/dev/null || pwd); }
# norm_path <path>: <path> with "/" for "\", in C:/... form (cygpath -m when present), and its
# folder resolved through symlinks (cd -P); unchanged when its folder does not exist.
norm_path() {
  local path=${1//\\//} folder
  if command -v cygpath > /dev/null 2>&1; then path=$(cygpath -m -- "$path" 2>/dev/null) || path=${1//\\//}; fi
  case "$path" in */*) folder=${path%/*} ;; *) folder=. ;; esac
  if folder=$(absolute_folder "${folder:-/}" 2>/dev/null); then
    printf '%s/%s\n' "${folder%/}" "${path##*/}"
  else
    printf '%s\n' "$path"
  fi
}
ws=${1//$'\r'/}; ws=${ws//\\//}; shift
[ -f "$ws/.orchestrator.json" ] || { echo "resume.sh: no .orchestrator.json in $ws" >&2; exit 1; }
ws=$(absolute_folder "$ws") || exit 1
prov=claude; run=0; drop=0; provider_given=0
if [ "$1" = "--run" ]; then run=1; prov=${2:-claude}
elif [ "$1" = "--provider" ]; then [ $# -ge 3 ] || usage; prov=$2; provider_given=1; shift 2; fi
if [ "$run" = 0 ] && [ "${1:-}" = "--drop" ]; then drop=1; shift; fi
case "$prov" in claude|codex|antigravity) ;; *) usage ;; esac
if [ "$drop" = 1 ] && [ "$provider_given" = 0 ]; then
  # --drop without --provider: the claude queue (the default, which also migrates legacy
  # state) and every other provider's queue that has lines, each under its own call and lock.
  drop_rc=0
  for p in claude codex antigravity; do
    [ "$p" = claude ] || [ -s "$ws/state/resume/$p.queue" ] || continue
    bash "$here/resume.sh" "$ws" --provider "$p" --drop "$@" || drop_rc=$?
  done
  exit "$drop_rc"
fi
state="$ws/state/resume"
queue="$state/$prov.queue"
idf="$state/$prov.automation"
lock="$state/.lock"
quota="$queue.quota"
running="$queue.running"
inflight='# resume-in-flight: '
mkdir -p "$state" || exit 1
field() { printf '%s\n' "$cfg" | awk -F '\t' -v path="$1" '$1 == path && $2 == "string" { print $3 }'; }
orca_() { bash "$here/orca.sh" "$ws" "$@"; }

locked=0
migration_lock=
lock_timed_out=0
take_lock() {
  bash "$here/lock.sh" take "$1" "${ORCHESTRATOR_LOCK_TIMEOUT:-60}" --pid "$$" && return 0
  lock_timed_out=1
  return 1
}
# lock_timeout_exit <what>: a --run that cannot take a lock says so and changes nothing more.
lock_timeout_exit() {
  echo "resume: lock timeout on $queue, $1" >&2
  exit 1
}
drop_lock() { bash "$here/lock.sh" drop "$1" --pid "$$"; }
unlock() {
  if [ "$locked" = 1 ]; then drop_lock "$lock" || return 1; locked=0; fi
}
release_locks() {
  unlock
  [ -z "$migration_lock" ] || drop_lock "$migration_lock"
}
trap release_locks EXIT
trap 'exit 1' HUP INT TERM
acquire() {
  take_lock "$lock" || return 1
  locked=1
}

append_line() { # append_line <file> <line> [additional grep patterns]; hold the queue lock
  local file=$1 entry=$2 tmp
  shift 2
  if [ -e "$file" ]; then
    [ -f "$file" ] || return 1
    grep -qxF -e "$entry" "$@" -- "$file"
    case $? in 0) return 0 ;; 1) ;; *) return 1 ;; esac
  fi
  tmp=$(mktemp "$file.XXXXXX") || return 1
  {
    { [ ! -f "$file" ] || awk '{ print }' "$file"; } &&
    printf '%s\n' "$entry"
  } > "$tmp" && mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

find_super() {
  local folder=$ws parent
  while :; do
    if [ -f "$folder/.orchestrator.json" ] &&
      tr -d '\r\n' < "$folder/.orchestrator.json" | grep -q '"level" *: *"super"'; then
      printf '%s\n' "$folder"
      return 0
    fi
    parent=$(absolute_folder "$folder/..") || return 1
    [ "$parent" != "$folder" ] || return 1
    folder=$parent
  done
}

# Read a literal shell word from the migration command prefix. Legacy lines were written
# with printf %q. Also accept ordinary single- and double-quoted paths. Never run the line.
legacy_word() {
  local plain='([^[:space:]\\'"'\"\$"'`;&|<>()]|\\.)+'
  local quoted='"[^"\\'"'\$"'`]*"|'"'[^']*'"
  local ansi="\\\$'([^'\\\\]|\\\\.)*'"
  local pattern="^[[:blank:]]*($plain|$quoted|$ansi)([[:blank:]]+|$)"
  local escape='^([^\\]*)\\(.)(.*)$' token
  [[ "$rest" =~ $pattern ]] || return 1
  token=${BASH_REMATCH[1]}
  rest=${rest:${#BASH_REMATCH[0]}}
  case "$token" in
    "\$'"*) token=${token#"\$'"}; word=$(printf '%b' "${token%\'}") ;;
    \"*\"|\'*\') word=${token:1:${#token}-2} ;;
    *)
      word=
      while [[ "$token" =~ $escape ]]; do
        word+=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
        token=${BASH_REMATCH[3]}
      done
      word+=$token ;;
  esac
}

legacy_owner() {
  local rest=${1#"$inflight"} super=$2 word parent target
  legacy_word && [ "$word" = bash ] && legacy_word || return 1
  word=${word//\\//}
  case "${word##*/}" in
    launch.sh) ;;
    continuation.sh) legacy_word && [ "$word" = wake ] || return 1 ;;
    *) return 1 ;;
  esac
  legacy_word && [ -n "$word" ] || return 1
  word=${word//\\//}
  case "$word" in
    /*|[a-zA-Z]:/*) absolute_folder "$word" 2>/dev/null ;;
    *)
      # Relative owners in old launch commands were written from an ancestor of the super.
      parent=$super
      while :; do
        if target=$(absolute_folder "$parent/$word" 2>/dev/null); then
          case "$target" in "$super"|"${super%/}/"*) printf '%s\n' "$target"; return 0 ;; esac
        fi
        target=$(absolute_folder "$parent/..") || return 1
        [ "$target" != "$parent" ] || return 1
        parent=$target
      done ;;
  esac
}

migrate_line() (
  local line=$1 file=$2 super=$3 target target_state target_lock
  target=$(legacy_owner "$line" "$super") || target=$super
  target_state="$target/state/resume"
  if [ "$target" != "$ws" ] && [ "$target" != "$super" ]; then
    target_lock="$target_state/.lock"
    mkdir -p "$target_state" && take_lock "$target_lock" || return 1
    trap 'drop_lock "$target_lock"' EXIT
  fi
  append_line "$target_state/$file" "$line"
)

migrate_queue() {
  local source=$1 file=$2 super=$3 line
  [ -e "$source" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    migrate_line "${line%$'\r'}" "$file" "$super" || return 1
  done < "$source" || return 1
  rm -f -- "$source"
}

move_legacy_file() {
  local source=$1 target=$2
  [ -e "$source" ] || return 0
  [ ! -d "$target" ] && mv -f -- "$source" "$target"
}

prepare_queue() {
  local super super_state super_lock old_queue old_id suffix provider legacy_queue legacy_found=0
  local -a legacy_suffixes=('' -claude -codex -antigravity)
  super=$(find_super) || { acquire; return $?; }
  super_state="$super/state/resume"
  super_lock="$super_state/.lock"
  old_queue="$super/state/resume-queue"
  old_id="$super/state/.resume-automation"
  for suffix in "${legacy_suffixes[@]}"; do
    legacy_queue="$old_queue$suffix.sh"
    if [ -e "$legacy_queue" ] || [ -e "$legacy_queue.running" ] ||
      [ -e "$legacy_queue.quota" ] || [ -e "$old_id$suffix" ]; then
      legacy_found=1
      break
    fi
  done
  # All migrations take the super lock before a sub lock. Ordinary runs never
  # need both locks, and a sub with no legacy state leaves the super untouched.
  if [ "$legacy_found" = 1 ] && [ "$ws" != "$super" ]; then
    mkdir -p "$super_state" && take_lock "$super_lock" || return 1
    migration_lock=$super_lock
  fi
  acquire || return 1
  [ "$legacy_found" = 1 ] || return 0

  for suffix in "${legacy_suffixes[@]}"; do
    provider=${suffix#-}; provider=${provider:-claude}
    legacy_queue="$old_queue$suffix.sh"
    migrate_queue "$legacy_queue.running" "$provider.queue.running" "$super" &&
      migrate_queue "$legacy_queue" "$provider.queue" "$super" &&
      move_legacy_file "$legacy_queue.quota" "$super_state/$provider.queue.quota" &&
      move_legacy_file "$old_id$suffix" "$super_state/$provider.automation" || return 1
  done
  if [ -n "$migration_lock" ]; then
    drop_lock "$migration_lock" || return 1
    migration_lock=
  fi
}

if ! prepare_queue; then
  if [ "$run" = 1 ] && [ "$lock_timed_out" = 1 ]; then lock_timeout_exit 'nothing replayed'; fi
  echo "resume.sh: could not prepare the queue in $state" >&2
  exit 1
fi
cfg=$(awk -f "$here/json-fields.awk" "$ws/.orchestrator.json") || exit 1

# Replace or remove one exact entry with the queue lock held. The file can shift while
# a command is running, since scheduling and --drop remain available during replay.
replace_queue_line() {
  local tmp
  tmp=$(mktemp "$queue.XXXXXX") || return 1
  if old_line=$1 new_line=${2:-} position=${3:-} awk '
    BEGIN {
      old = ENVIRON["old_line"]; replacement = ENVIRON["new_line"]
      front = ENVIRON["position"] == "front"
      if (front) print replacement
    }
    { sub(/\r$/, "") }
    !found && $0 == old {
      found = 1
      if (!front && replacement != "") print replacement
      next
    }
    { print }
    END { if (!found) exit 1 }
  ' "$queue" > "$tmp" && mv -f -- "$tmp" "$queue"; then
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

read_head() {
  if [ -s "$running" ]; then
    echo "resume.sh: reconcile the interrupted legacy batch in $running before replay" >&2
    return 1
  fi
  local kept
  found=0
  [ -s "$queue" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    for kept in "${kept_lines[@]}"; do
      if [ "$line" = "$kept" ]; then continue 2; fi
    done
    found=1
    return 0
  done < "$queue"
  return 0
}

failures="$state/$prov.failures"

failure_count() {
  local row count
  if [ -f "$failures" ]; then
    while IFS= read -r row || [ -n "$row" ]; do
      row=${row%$'\r'}
      count=${row%%$'\t'*}
      if [[ "$row" == *$'\t'* && "$count" =~ ^[12]$ && "${row#*$'\t'}" == "$1" ]]; then
        printf '%s\n' "$count"
        return 0
      fi
    done < "$failures" || return 1
  fi
  echo 0
}

set_failure_count() {
  local tmp source=$failures
  if [ ! -e "$source" ]; then
    [ "$2" != 0 ] || return 0
    source=/dev/null
  fi
  tmp=$(mktemp "$failures.XXXXXX") || return 1
  if failed_line=$1 new_count=$2 awk '
    BEGIN { line = ENVIRON["failed_line"]; count = ENVIRON["new_count"] }
    {
      sub(/\r$/, "")
      tab = index($0, "\t")
      if (!tab || substr($0, tab + 1) != line) print
    }
    END { if (count > 0) printf "%s\t%s\n", count, line }
  ' "$source" > "$tmp" && mv -f -- "$tmp" "$failures"; then
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

orphans="$state/$prov.orphans"

list_automations() {
  local out fields
  if ! out=$(orca_ --whole automations list --json) ||
    ! fields=$(printf '%s\n' "$out" | awk -f "$here/json-fields.awk") ||
    ! grep -qxF $'/ok\tliteral\ttrue' <<< "$fields"; then
    echo "resume.sh: could not list Orca automations" >&2
    return 1
  fi
  automations=$(printf '%s\n' "$fields" | awk -F '\t' '
    $1 ~ /^\/result\/automations\/[0-9]+\/(id|name|prompt)$/ && $2 == "string" {
      split($1, path, "/")
      if (path[5] == "id" && $3 ~ /^[[:alnum:]_][[:alnum:]_-]*$/) ids[path[4]] = $3
      if (path[5] == "name") names[path[4]] = $3
      if (path[5] == "prompt") { p = $3; gsub(/[\t\r\n]+/, " ", p); prompts[path[4]] = p }
    }
    END { for (i in ids) printf "%s\t%s\t%s\n", ids[i], names[i], prompts[i] }
  ')
}

remove_automation() {
  local out fields
  out=$(orca_ --whole automations remove "$1" --json) &&
    fields=$(printf '%s\n' "$out" | awk -f "$here/json-fields.awk") &&
    grep -qxF $'/ok\tliteral\ttrue' <<< "$fields" &&
    grep -qxF $'/result/removed\tliteral\ttrue' <<< "$fields"
}

retry_orphans() {
  [ -s "$orphans" ] || return 0
  local id tmp
  tmp=$(mktemp "$orphans.XXXXXX") || return 1
  while IFS= read -r id || [ -n "$id" ]; do
    id=${id%$'\r'}
    if [[ "$automations" == "$id"$'\t'* || "$automations" == *$'\n'"$id"$'\t'* ]]; then
      if ! remove_automation "$id" && ! printf '%s\n' "$id" >> "$tmp"; then
        rm -f -- "$tmp"
        return 1
      fi
      # This list is a snapshot. An orphan stays out of the scheduling decision even if
      # removal failed again, so it is neither kept nor removed twice in this call.
      automations=$(printf '%s\n' "$automations" | awk -F '\t' -v id="$id" '$1 != id')
    fi
  done < "$orphans"
  if [ -s "$tmp" ]; then
    mv -f -- "$tmp" "$orphans" || { rm -f -- "$tmp"; return 1; }
  else
    rm -f -- "$tmp" "$orphans"
  fi
}

create_automation_id() {
  local token previous= key= depth=0
  local -a objects
  # Tokenize JSON strings whole so a prompt or a nested object cannot supply the id.
  while IFS= read -r token; do
    case "$token" in
      '{'|'[') depth=$((depth + 1)); objects[depth]=$token$key ;;
      '}'|']') depth=$((depth - 1)) ;;
      ':') key=$previous; continue ;;
      \"*)
        if [ "$depth" = 3 ] && [ "${objects[1]}" = '{' ] &&
          [ "${objects[2]}" = '{"result"' ] && [ "${objects[3]}" = '{"automation"' ] &&
          [ "$key" = '"id"' ]; then
          printf '%s\n' "$token" | sed -nE 's/^"([[:alnum:]_][[:alnum:]_-]*)"$/\1/p'
          return
        fi ;;
    esac
    previous=$token
    key=
  done < <(printf '%s' "$1" | tr -d '\r\n' | grep -oE '"([^"\\]|\\.)*"|[][{}:,]')
}

remove_resume_automation() {
  local id
  [ -f "$idf" ] || return 0
  read -r id _ < "$idf"
  id=${id%$'\r'}
  if [ -n "$id" ]; then
    if remove_automation "$id"; then
      printf 'removed the resume automation %s%s\n' "$id" "${1:-}"
    else
      append_line "$orphans" "$id" || return 1
      echo "resume.sh: could not remove automation $id; recorded in $orphans" >&2
    fi
  fi
  rm -f -- "$idf"
}

epoch_of() {
  date -d "$1" +%s 2>/dev/null ||
    date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null
}

date_at() {
  local seconds=$1
  shift
  date -d "@$seconds" "$@" 2>/dev/null || date -r "$seconds" "$@"
}

# decode_words <line>: the shell words of a queued or recorded line in replay_args, never run.
decode_words() {
  local rest=$1 word token decoded
  local ansi="^[[:blank:]]*\\\$'(([^'\\\\]|\\\\.)*)'([[:blank:]]+|$)"
  local escape='^([^\\]*)\\(.)(.*)$'
  replay_args=()
  while [[ "$rest" =~ [^[:blank:]] ]]; do
    if [[ "$rest" =~ $ansi ]]; then
      # printf %q also emits ANSI-C words. Keep trailing newlines and decode
      # escaped apostrophes, which printf %b does not handle on its own.
      token=${BASH_REMATCH[1]}
      rest=${rest:${#BASH_REMATCH[0]}}
      decoded=
      while [[ "$token" =~ $escape ]]; do
        decoded+=${BASH_REMATCH[1]}
        case ${BASH_REMATCH[2]} in
          "'") decoded+='\x27' ;;
          *) decoded+="\\${BASH_REMATCH[2]}" ;;
        esac
        token=${BASH_REMATCH[3]}
      done
      printf -v word '%b' "$decoded$token"
    else
      legacy_word || return 1
    fi
    replay_args+=("$word")
  done
}

read_replay_command() {
  decode_words "$1" || return 1
  [ "${#replay_args[@]}" -ge 3 ] && [ "${replay_args[0]}" = bash ] || return 1
  # Only this skill's own scripts, compared exactly after normalising both sides: either slash
  # style, a C:/ or /c/ form, or a symlinked skill folder name the same file.
  local script=${replay_args[1]}
  case "$script" in
    "$skill/scripts/launch.sh"|"$skill/scripts/continuation.sh") ;;
    *) script=$(norm_path "$script") ;;
  esac
  case "$script" in
    "$skill/scripts/launch.sh"|"$native_skill/scripts/launch.sh") replay_kind=launch ;;
    "$skill/scripts/continuation.sh"|"$native_skill/scripts/continuation.sh")
      [ "${#replay_args[@]}" -ge 4 ] && [ "${replay_args[2]}" = wake ] || return 1
      replay_kind=wake ;;
    *) return 1 ;;
  esac
  replay_args[1]=$script # the replay runs the script by its normalised path
}

# start_task <first index>: the --task-title and --task of the start words in replay_args from
# that index (launch.sh's own flags allowed first), in task_title and task_id, and where it
# starts: its --terminal and --worktree values in task_terminal and task_worktree.
start_task() {
  local i=$1 arg
  task_title= task_id= task_terminal= task_worktree=
  while [ "$i" -lt "${#replay_args[@]}" ]; do
    arg=${replay_args[i]}
    case "$arg" in
      --) break ;;
      --task-title) task_title=${replay_args[i+1]:-}; i=$((i + 2)); continue ;;
      --task-title=*) task_title=${arg#*=} ;;
      --task) task_id=${replay_args[i+1]:-}; i=$((i + 2)); continue ;;
      --task=*) task_id=${arg#*=} ;;
      --terminal) task_terminal=${replay_args[i+1]:-}; i=$((i + 2)); continue ;;
      --terminal=*) task_terminal=${arg#*=} ;;
      --worktree) task_worktree=${replay_args[i+1]:-}; i=$((i + 2)); continue ;;
      --worktree=*) task_worktree=${arg#*=} ;;
      --provider|--spec-file|--spec|--prompt|--on|--agent|--deps|--parent|\
      --name|--repo|--base-branch|--display-name|--comment|--setup|--retry-of|--timeout-ms|--run|\
      --from|--retry-request|--item|--for|--environment|--pairing-code|--model|--effort)
        i=$((i + 2)); continue ;;
    esac
    i=$((i + 1))
  done
}

# same_task <title> <id>: the start decoded in replay_args (a queued launch.sh line) names it.
same_task() {
  start_task 3
  { [ -n "$1" ] && [ "$task_title" = "$1" ]; } || { [ -n "$2" ] && [ "$task_id" = "$2" ]; }
}

# live_dispatch: does the queued start in replay_args already run? It looks for a dispatch that
# launch.sh recorded in the owner's state/launches/ for the same task (title or ID) in the same
# place: the same --terminal and --worktree values as the queued argv, when the queued argv has
# them (a start of the same title elsewhere is another start and never counts).
#   0  live: the line can be dropped (its id in live_id)
#   1  none: replay the line
#   2  doubtful: the same start is live in Orca but its task is not active (move to .reconcile,
#      the reason in live_why)
# Orca's concise `worker-show --json` (checked on a real answer) gives result.liveness (live,
# exited, unverifiable), result.state (starting, ready, start_unknown, succeeded, failed,
# stopped) and result.stage (input_accepted, ..., settled once the task completed). Active means
# liveness live, state starting or ready, and a stage other than settled. A live dispatch whose
# task completed (settled, succeeded) or whose start is unknown is doubtful, never live.
live_dispatch() {
  local -a queued=("${replay_args[@]}")
  local title id terminal worktree rec saved fields state stage found=1
  start_task 3
  title=$task_title id=$task_id terminal=$task_terminal worktree=${task_worktree//\//}
  live_id= live_why=
  if [ -n "$title$id" ]; then
    for rec in "${queued[2]}/state/launches"/*.argv; do
      [ -f "$rec" ] || continue
      saved=$(awk -F '\t' '$1 == "argv" { sub(/^[^\t]*\t/, ""); sub(/\r$/, ""); print; exit }' "$rec")
      decode_words "$saved" || continue
      start_task 0
      { [ -n "$title" ] && [ "$task_title" = "$title" ]; } || { [ -n "$id" ] && [ "$task_id" = "$id" ]; } || continue
      [ -z "$terminal" ] || [ "$task_terminal" = "$terminal" ] || continue
      [ -z "$worktree" ] || [ "${task_worktree//\//}" = "$worktree" ] || continue
      live_id=$(awk -F '\t' '$1 == "dispatch" { sub(/\r$/, "", $2); print $2; exit }' "$rec")
      [ -n "$live_id" ] || live_id=$(basename "$rec" .argv)
      if fields=$(orca_ --whole orchestration worker-show --dispatch "$live_id" --json 2>/dev/null |
        awk -f "$here/json-fields.awk") &&
        grep -qxF $'/ok\tliteral\ttrue' <<< "$fields" &&
        grep -qxF $'/result/liveness\tstring\tlive' <<< "$fields"; then
        state=$(awk -F '\t' '$1 == "/result/state" && $2 == "string" { print $3; exit }' <<< "$fields")
        stage=$(awk -F '\t' '$1 == "/result/stage" && $2 == "string" { print $3; exit }' <<< "$fields")
        case "$state" in
          starting|ready) [ "$stage" = settled ] || { found=0; break; } ;;
        esac
        live_why="dispatch $live_id of the same task is live but not active (state ${state:-none}, stage ${stage:-none})"
        found=2
        break
      fi
      live_id=
    done
  fi
  replay_args=("${queued[@]}")
  start_task 3
  return "$found"
}

# A cut replay is retried 5 minutes on, not at the next backoff.
near_retry() {
  date_at "$(( $(date +%s) + 300 ))" -u +%Y-%m-%dT%H:%M:%SZ
}

replay_backoff() {
  local file="$state/$prov.backoff" count=0 delay tmp
  if [ -f "$file" ]; then
    count=$(tr -d '\r\n' < "$file") || return 1
    if [[ "$count" =~ ^[0-9]+$ ]]; then count=$((10#$count)); else count=0; fi
  fi
  case "$count" in
    0) delay=1800 ;;
    1) delay=3600 ;;
    2) delay=7200 ;;
    *) delay=14400 ;;
  esac
  tmp=$(mktemp "$file.XXXXXX") || return 1
  if ! { printf '%s\n' "$((count + 1))" > "$tmp" && mv -f -- "$tmp" "$file"; }; then
    rm -f -- "$tmp"
    return 1
  fi
  date_at "$(( $(date +%s) + delay ))" -u +%Y-%m-%dT%H:%M:%SZ
}

move_to_dead() {
  printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$command" >> "$dead_file" &&
    remove_replayed_line || return 1
  dead_count=$((dead_count + 1))
}

move_to_reconcile() {
  {
    printf '# %s\n' "$1"
    if [ -n "${3:-}" ]; then printf '# %s\n' "$3"; fi
    printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$command"
  } >> "$reconcile_file" &&
    remove_replayed_line || return 1
  reconcile_count=$((reconcile_count + 1))
}

remove_replayed_line() {
  set_failure_count "$command" 0 && replace_queue_line "$line"
}

if { [ "$run" = 1 ] || [ "$drop" = 1 ]; } && [ -s "$orphans" ]; then
  if list_automations; then retry_orphans || exit 1; fi
fi

if [ "$run" = 1 ]; then
  # The queue lock is released while running a command (a wake can call --drop).
  # A separate provider lock lets another run distinguish a crash from a live replay.
  replay_lock="$state/$prov.run.lock"
  if ! bash "$here/lock.sh" take "$replay_lock" 0 --pid "$$" 2>/dev/null; then
    # A live run holds it (lock.sh reclaims a dead pid on this host or an ownerless lock
    # older than 10 s). Leave the queue alone and keep a retry armed after the live run.
    [ -d "$replay_lock" ] || exit 1
    echo "resume: a run is in progress"
    unlock || exit 1
    bash "$here/resume.sh" "$ws" --provider "$prov" "$(near_retry)" > /dev/null ||
      { echo "resume.sh: could not arm the near retry" >&2; exit 1; }
    exit 0
  fi
  replay_output=
  trap 'release_locks; drop_lock "$replay_lock"; if [ -n "$replay_output" ]; then rm -f -- "$replay_output"; fi' EXIT
  skill=$(cd "$here/.." && pwd) || exit 1
  native_skill=$(absolute_folder "$skill") || exit 1
  dead_file="$state/$prov.dead"
  reconcile_file="$state/$prov.reconcile"
  done_count=0 dead_count=0 reconcile_count=0 kept_count=0
  kept_lines=()
  read_head || exit 1
  echo "provider: $prov"
  if [ "$found" = 0 ]; then
    remove_resume_automation || exit 1
  else
    # The automation stays until the queue is replayed: a run cut short (a tool call ends at
    # 2 minutes) is resumed by a near retry. Each finished line leaves the queue at once.
    queued=$(awk 'END { print NR }' "$queue") || queued=0
    if [ "$queued" -gt 1 ]; then
      echo "note: $queued commands queued: run this in the background, a tool call is cut at 2 minutes (a cut run resumes from the resume automation)"
    fi
    unlock || exit 1
    bash "$here/resume.sh" "$ws" --provider "$prov" "$(near_retry)" > /dev/null ||
      echo "resume.sh: could not arm the near retry; a cut run waits for the next manual --run" >&2
    acquire || lock_timeout_exit 'nothing replayed'
    read_head || exit 1
  fi
  quota_at=
  while [ "$found" = 1 ]; do
    command=${line#"$inflight"}
    if ! read_replay_command "$command"; then
      move_to_dead 'not allowed' || exit 1
    elif [ "$replay_kind" = launch ] && { live_rc=0; live_dispatch || live_rc=$?; [ "$live_rc" != 1 ]; }; then
      if [ "$live_rc" = 0 ]; then
        echo "skipped: ${task_title:-$task_id} has a live dispatch $live_id"
        remove_replayed_line || exit 1
      else
        echo "reconcile: ${task_title:-$task_id}: $live_why"
        move_to_reconcile "$live_why" - || exit 1
      fi
    elif [ "$command" != "$line" ] && [ "$replay_kind" = launch ]; then
      move_to_reconcile 'interrupted run' - || exit 1
    else
      replay_output=$(mktemp "$state/$prov.stdout.XXXXXX") || exit 1
      rm -f -- "$quota" || exit 1
      if [ "$line" = "$command" ]; then
        replace_queue_line "$line" "$inflight$command" || exit 1
        line="$inflight$command"
      fi
      unlock || exit 1
      echo "rerun: $command"
      ORCHESTRATOR_RESUME_QUOTA="$quota" bash "${replay_args[@]:1}" | tee -- "$replay_output"
      replay_status=("${PIPESTATUS[@]}")
      rc=${replay_status[0]}
      echo "exit: $rc"
      acquire || lock_timeout_exit 'the replayed line stays in flight for the next run'
      next=
      if [ "$rc" = 3 ] && [ -s "$quota" ]; then
        IFS= read -r next < "$quota"
        next=${next%$'\r'}
      fi
      rm -f -- "$quota" || exit 1
      receipt_status=1
      if [ "$rc" != 0 ] && [ "$replay_kind" = launch ]; then
        grep -q '^(whole answer: ' "$replay_output"
        receipt_status=$?
      fi
      if [ "$rc" = 0 ]; then
        remove_replayed_line || exit 1
        done_count=$((done_count + 1))
      elif [ -n "$next" ] && epoch_of "$next" >/dev/null; then
        replace_queue_line "$line" "$command" front || exit 1
        quota_at=$next
        break
      elif [ "$replay_kind" = launch ] && {
        [ "${replay_status[1]}" != 0 ] || [ "$receipt_status" != 1 ]
      }; then
        recovery=$(sed -n '/^Retry from the same directory and host: MSYS_NO_PATHCONV=1 orca agent launch /p' "$replay_output" | tail -1)
        move_to_reconcile 'start may have happened' "$rc" "$recovery" || exit 1
      else
        count=$(failure_count "$command") || exit 1
        count=$((count + 1))
        if [ "$count" -ge 3 ]; then
          move_to_dead "failed 3 times, last exit $rc" || exit 1
        else
          set_failure_count "$command" "$count" && replace_queue_line "$line" "$command" || exit 1
          kept_lines+=("$command")
        fi
      fi
      rm -f -- "$replay_output" || exit 1
      replay_output=
    fi
    read_head || exit 1
  done

  at=$quota_at
  run_rc=0
  if [ -s "$queue" ]; then
    kept_count=$(awk 'END { print NR }' "$queue") || exit 1
    run_rc=1
    if [ -z "$at" ]; then
      at=$(replay_backoff) || echo "resume.sh: could not set the replay backoff (the near retry stays)" >&2
    fi
  fi
  # The near retry is replaced by the later time, or removed with an empty queue.
  if [ -n "$at" ] || [ ! -s "$queue" ]; then
    remove_resume_automation "$([ -s "$queue" ] || echo ' (queue empty)')" || exit 1
  fi
  unlock || exit 1
  if [ -n "$at" ]; then
    if bash "$here/resume.sh" "$ws" --provider "$prov" "$at" && [ -n "$quota_at" ]; then
      run_rc=3
    fi
  fi
  if [ "$kept_count" = 0 ]; then
    echo "queue empty: resume the workspace (usage-limits.md, 'After a crash or restart, resume')"
  fi
  [ "$dead_count" = 0 ] || echo "attention: $dead_file"
  [ "$reconcile_count" = 0 ] || echo "attention: $reconcile_file"
  echo "run: $done_count done, $kept_count kept, $dead_count dead, $reconcile_count reconcile"
  exit "$run_rc"
fi

if [ "$drop" = 1 ] && { [ "${1:-}" = --task ] || [ "${1:-}" = --task-title ]; }; then
  # --drop --task <id> | --task-title <title> (both allowed): every queued start of that task.
  want_title= want_id=
  while [ $# -gt 0 ]; do
    case "$1" in
      --task) [ $# -ge 2 ] || usage; want_id=$2; shift 2 ;;
      --task-title) [ $# -ge 2 ] || usage; want_title=$2; shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$want_title$want_id" ] || usage
  skill=$(cd "$here/.." && pwd) || exit 1
  native_skill=$(absolute_folder "$skill") || exit 1
  lines=()
  if [ -f "$queue" ]; then
    while IFS= read -r line || [ -n "$line" ]; do lines+=("${line%$'\r'}"); done < "$queue"
  fi
  dropped=0
  for line in "${lines[@]}"; do
    [[ "$line" != "$inflight"* ]] || continue
    read_replay_command "$line" && [ "$replay_kind" = launch ] &&
      same_task "$want_title" "$want_id" || continue
    set_failure_count "$line" 0 && replace_queue_line "$line" || exit 1
    echo "dropped: $line"
    dropped=1
  done
  if [ "$dropped" = 1 ] && [ ! -s "$queue" ]; then remove_resume_automation ' (queue empty)' || exit 1; fi
  exit 0
fi

if [ "$drop" = 1 ]; then
  [ $# -ge 1 ] || usage
  line=$(printf '%q ' "$@"); line=${line% }
  if [ -f "$queue" ] && grep -qxF -e "$line" -e "$line"$'\r' -- "$queue"; then
    set_failure_count "$line" 0 && replace_queue_line "$line" || exit 1
    echo "dropped: $line"
  fi
  if [ ! -s "$queue" ]; then remove_resume_automation ' (queue empty)' || exit 1; fi
  exit 0
fi

[ $# -ge 1 ] || usage; at=$1; shift
epoch=$(epoch_of "$at") || { echo "resume.sh: not a time: $at" >&2; exit 2; }
# Cron has minute resolution plus day and month: a missed minute recurs a year later.
now=$(date +%s); [ "$epoch" -lt $((now + 120)) ] && epoch=$((now + 120))
epoch=$(( (epoch + 59) / 60 * 60 ))
iso=$(date_at "$epoch" -u +%Y-%m-%dT%H:%M:%SZ) || exit 1

appended=0
if [ $# -gt 0 ]; then
  line=$(printf '%q ' "$@"); line=${line% }
  if [ -f "$queue" ]; then
    grep -qxF -e "$line" -e "$line"$'\r' -e "$inflight$line" -e "$inflight$line"$'\r' -- "$queue"
    case $? in 0) appended=0 ;; 1) appended=1 ;; *) exit 1 ;; esac
  else
    appended=1
  fi
  if [ "$appended" = 1 ]; then append_line "$queue" "$line" || exit 1; fi
fi

schedule_failed() {
  if [ "$appended" = 1 ] && ! replace_queue_line "$line"; then
    echo "resume.sh: could not roll back the new command in $queue" >&2
    exit 1
  fi
  echo "reset-at: $iso (not queued)"
  exit 1
}
list_automations && retry_orphans || schedule_failed

digest=$(printf %s "$ws" | cksum | awk '{ printf "%08x", $1 }') || schedule_failed
legacy_name="orchestrator-resume ${ws##*/} $prov"
name="$legacy_name $digest"
saved_id= old= kept= candidates=()
if [ -f "$idf" ]; then
  read -r saved_id old < "$idf"
  saved_id=${saved_id%$'\r'}
  old=${old%$'\r'}
fi
# Only the local receipt gives us a confirmed time. Treat a matching name without that
# receipt as later and replace it, since keeping it could miss the requested wake.
# Orca's list is global: only the saved id, the exact scoped name, or a legacy (digest-free)
# name whose prompt names this folder and provider is ours. Never remove another owner's.
legacy_proof="\"$ws\" --run $prov"
while IFS=$'\t' read -r id listed_name listed_prompt; do
  [ -n "$id" ] || continue
  if [ "$id" != "$saved_id" ] && [ "$listed_name" != "$name" ]; then
    [ "$listed_name" = "$legacy_name" ] && [[ "${listed_prompt//\\/}" == *"$legacy_proof"* ]] || continue
  fi
  candidates+=("$id")
  if [ "$id" = "$saved_id" ] && [ -n "$old" ] &&
    old_epoch=$(epoch_of "$old") && [ "$old_epoch" -le "$epoch" ] && [ "$old_epoch" -gt "$now" ]; then
    kept=$id
  fi
done <<< "$automations"

if [ -z "$kept" ]; then
  skill=$(absolute_folder "$here/..") || schedule_failed
  prompt="This session only runs: bash \"$skill/scripts/resume.sh\" \"$ws\" --run $prov. A replay can take several minutes: run the command in the background or with a 10-minute timeout, and wait for it to finish before ending the turn. It does not take the folder's session lock, does no other work, and ends its turn after the command."
  bot=$(field /bot)
  if [ -n "$bot" ]; then
    destination=(--bot "$bot" --runs-in chat --once --by "$iso")
  else
    role=super
    [ "$(field /level)" != sub ] || role=sub
    agent=$(field "/agents/$role/agent")
    [ -n "$agent" ] || agent=$(field /agents/default/agent)
    tier=$(field "/agents/$role/tier")
    super_cfg=
    if super=$(find_super) && [ "$super" != "$ws" ]; then
      super_cfg=$(awk -f "$here/json-fields.awk" "$super/.orchestrator.json") || super_cfg=
      [ -n "$agent" ] || agent=$(cfg=$super_cfg field "/agents/$role/agent")
      [ -n "$agent" ] || agent=$(cfg=$super_cfg field /agents/default/agent)
      [ -n "$tier" ] || tier=$(cfg=$super_cfg field "/agents/$role/tier")
    fi
    agent=${agent:-claude}
    tier=${tier:-standard}
    model=$(field "/tiers/$agent/$tier/model")
    effort=$(field "/tiers/$agent/$tier/effort")
    if [ -z "$model" ] && [ -n "$super_cfg" ]; then
      model=$(cfg=$super_cfg field "/tiers/$agent/$tier/model")
      effort=$(cfg=$super_cfg field "/tiers/$agent/$tier/effort")
    fi
    # --once is for bots only. The date in the cron limits it to one run each year,
    # and --run removes the automation.
    cron=$(date_at "$epoch" +'%M %H %d %m *' | sed -E 's/(^| )0([0-9])/\1\2/g')
    [ -n "$cron" ] || schedule_failed
    # Orca refuses --extra-agent-args with --reuse-session. The automation runs once, so a
    # modeled tier gets a fresh session with its model; a model-free tier may reuse one.
    destination=(--provider "$agent" --workspace "path:$ws" --workspace-mode existing --trigger "$cron")
    if [ -z "$model" ]; then
      destination+=(--reuse-session)
    else
      if ! [[ "$model" =~ ^[[:alnum:]_./:+-]+$ && "$effort" =~ ^[[:alnum:]_-]*$ ]]; then
        echo "resume.sh: set a valid model and optional effort at tiers.$agent.$tier" >&2
        schedule_failed
      fi
      agent_args="--model $model"
      [ -z "$effort" ] || agent_args+=" --effort $effort"
      destination+=("--extra-agent-args=$agent_args")
    fi
  fi
fi

for id in "${candidates[@]}"; do
  [ "$id" = "$kept" ] && continue
  remove_automation "$id" || append_line "$orphans" "$id" || schedule_failed
done
if [ -n "$kept" ]; then
  echo "resume-at: $old"
  echo "resume-automation: $kept (kept)"
  exit 0
fi
rm -f -- "$idf" || schedule_failed

# Orca chooses the precheck shell, which may lack Git Bash. A skipped cron run would not
# recur for a year. --run checks the quota itself and rearms on exit 3.
if out=$(orca_ --whole automations create --name "$name" "${destination[@]}" --prompt "$prompt" --json); then
  id=$(create_automation_id "$out")
else
  id=
fi
if [ -z "$id" ]; then
  echo "resume.sh: Orca did not create the automation: $out" >&2
  schedule_failed
fi
tmp=$(mktemp "$idf.XXXXXX") || schedule_failed
if ! { printf '%s %s\n' "$id" "$iso" > "$tmp" && mv -f -- "$tmp" "$idf"; }; then
  rm -f -- "$tmp"
  schedule_failed
fi
echo "resume-at: $iso"
echo "resume-automation: $id"
exit 0
