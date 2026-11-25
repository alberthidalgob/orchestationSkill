#!/usr/bin/env bash
# continuation.sh: carry on a task that a usage limit stopped mid-work (references/usage-limits.md,
# "When the usage limit stops everything" and "Resuming on its own").
#
#   continuation.sh hit  <folder> --task T --dispatch D --terminal H --agent A [--model M]
#                        [--worktree W] --step S --done X --next N -- <worker-start arguments...>
#   continuation.sh hit  <folder> --task T --session ID --agent A [--model M]
#                        [--worktree W] --step S --done X --next N -- <independent launch arguments...>
#   continuation.sh wake <folder> <task>
#   continuation.sh scan <folder>
#   continuation.sh done <folder> <task>
#   continuation.sh show <folder>
#
# <folder> is the orchestrator that owns the task (the super for a sub, a sub for its worker).
# The checkpoint is <folder>/state/continuation/<task>.tsv, one "key TAB value" per line, written
# atomically (a temporary file in the same folder, then a rename). Tabs and line breaks in a
# value become spaces. Writes hold the per-task lock. The argv field stores the original
# arguments with absolute spec and worktree paths for a replacement.
#
# hit   saves the session, checkpoint and original worker-start arguments, reads the provider's
#       limit with quota.sh and schedules one wake at the latest reset of the limits at 95 % or
#       more, plus 5 minutes, or with backoff when an exhausted limit gives no reset. The wake is
#       `continuation.sh wake <folder> <task>` in the owner's resume queue for that provider
#       (resume.sh, which keeps one queue and one Orca automation per provider and never queues a
#       line twice). A second hit of the same task replaces the checkpoint and keeps that one line.
#       A stale dispatch cannot replace a checkpoint for a resumed task.
#       No exhausted window found: no wake is scheduled; "wake: unknown: <why>" is recorded, and the task is
#       woken by the next orchestrator start (reload.sh lists it) or by the user. Orca refused the
#       automation: "wake: failed: <why>" is recorded and the exit is 1; the wake is queued only if
#       resume.sh kept the line (its "reset-at: <ISO time> (not queued)" output says when it did not).
# wake  sends the next step to the original session when its dispatch is live and its terminal
#       is listed. A successful read of a dispatch that is no longer live allows one new session
#       through launch.sh, which retires the previous dispatch's launch record once the replacement
#       is recorded. A wake that finds no checkpoint, a task already resumed, or a completed
#       or cancelled task only cleans up. Failed inventory reads and live dispatches missing
#       from the terminal list require reconciliation. An unverifiable dispatch counts as
#       gone only with an absent terminal and terminal state (abandoned, failed, cancelled
#       or exited). A send must have ok: true with no follow_up. The replacement uses
#       <task>.resume-spec.md in the checkpoint folder. Legacy checkpoints without argv and
#       unconfirmed launches require reconciliation.
#       A wake that finds the limit still at 95 % or more rearms at the reset or with backoff
#       if there is no reset time. Under resume.sh --run it
#       hands the new time back (exit 3), otherwise it queues it.
#       For an independent sub, send the checkpoint to its listed session ID. A complete list
#       without that ID allows a new independent launch. If Orca explicitly refuses terminal
#       session ID mail before sending, resolve the same session's current pane and use its handle.
#       An independent launch awaiting its ID keeps its terminal, pane and operation receipt.
#       The next wake or hit looks up the ID by pane. Wakes rearm while the receipt is unresolved.
#       Two wakes at once: the second finds the task's lock held and does nothing.
# scan  finds workers stopped on a usage limit that never ran `hit` themselves: for each
#       state/launches/<dispatch>.argv (written by launch.sh) whose dispatch is absent from the
#       current and previous dispatch fields of all checkpoints, it reads the worker
#       (worker-show) and, when the worker is not busy, the last 40 lines of its terminal; a limit
#       message of its agent (limit_patterns below) runs `hit` with the recorded argv. A record of a
#       completed task, or of an ended worker whose terminal is gone, is deleted; a failed read keeps it.
#       For a scan-created checkpoint, step and done are "unknown (found by scan)" and next is
#       "continue the task from its spec and its last commit". Concurrent scans can both call hit
#       for the same dispatch; the per-task lock serializes the checkpoint writes.
#       Exit 0 all handled or skipped, 1 a hit failed.
# done  clears the task's checkpoint and its pending wake. Run it when the task is complete.
# show  prints the open checkpoints of <folder>, for reload.sh.
#
# Exit 0 done or nothing to do, 1 failed (the reason on stderr), 2 usage, 3 rearmed under
# resume.sh --run (the new time is in $ORCHESTRATOR_RESUME_QUOTA).

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: continuation.sh hit|wake|done|show|scan <folder> ... (see the header)" >&2; exit 2; }
[ $# -ge 2 ] || usage
command=$1; folder=${2//$'\r'/}; folder=${folder//\\//}; shift 2
[ -f "$folder/.orchestrator.json" ] || { echo "continuation.sh: not an orchestrator folder: $folder" >&2; exit 1; }
folder=$(CDPATH= cd -- "$folder" && pwd) || exit 1
store="$folder/state/continuation"

valid_task() { [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "continuation.sh: not a task id: $1" >&2; exit 2; }; }
valid_session_id() { [[ "${1#orca_session_id:}" =~ ^[A-Za-z0-9_.-]+$ && "${1#orca_session_id:}" != pending ]]; }
checkpoint_of() { printf '%s/%s.tsv' "$store" "$1"; }
value() { awk -F '\t' -v key="$2" '$1 == key { sub(/\r$/, ""); print substr($0, length(key) + 2); exit }' "$1"; }
one_line() { printf '%s' "$1" | tr '\t\r\n' '   '; }

# write_checkpoint <file> <key> <value> ...: the whole record, replaced in one rename
write_checkpoint() {
  local file=$1 tmp; shift
  tmp=$(mktemp "$file.XXXXXX") || return 1
  while [ $# -ge 2 ]; do printf '%s\t%s\n' "$1" "$(one_line "$2")"; shift 2; done > "$tmp" &&
    mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

# set_fields <file> <key> <value> ...: the record with these keys changed, in one rename
set_fields() {
  local file=$1 tmp; shift
  tmp=$(mktemp "$file.XXXXXX") || return 1
  local -a pairs=("$@")
  {
    awk -F '\t' -v keys="$(for ((i=0; i<${#pairs[@]}; i+=2)); do printf '%s\n' "${pairs[i]}"; done)" '
      BEGIN { n = split(keys, k, "\n"); for (i = 1; i <= n; i++) drop[k[i]] = 1 }
      !($1 in drop)' "$file" &&
    for ((i=0; i<${#pairs[@]}; i+=2)); do printf '%s\t%s\n' "${pairs[i]}" "$(one_line "${pairs[i+1]}")"; done
  } > "$tmp" && mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

lock_dir=""
release() { [ -z "$lock_dir" ] || bash "$here/lock.sh" drop "$lock_dir" --pid "$$"; }
trap release EXIT
trap 'exit 1' HUP INT TERM
# take_lock <task> <timeout>: 2 means another caller holds the lock
take_lock() {
  local lock="$store/$1.lock" error
  mkdir -p "$store" || return 1
  if error=$(bash "$here/lock.sh" take "$lock" "$2" --pid "$$" 2>&1); then
    lock_dir=$lock
    return 0
  fi
  if [ "$2" = 0 ] && [[ "$error" == *' held by pid '* ]]; then return 2; fi
  printf '%s\n' "$error" >&2
  return 1
}

iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
epoch_of() { date -d "$1" +%s 2>/dev/null || date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s; }
now=$(date +%s)

# The limit messages of each agent, one extended regex per agent, matched case-insensitively
# against the last lines of a worker's terminal by `scan`. ADD OR FIX A STRING HERE ONLY.
# NOT VERIFIED LIVE: these are the messages as documented or remembered, not read from a real
# stop. Other agents have none, so they are not scanned by text.
limit_patterns() {
  case "$1" in
    claude) echo "usage limit reached|[0-9]+-hour limit reached|weekly limit reached|you.{1,3}ve hit your limit|limit reached .* resets" ;;
    codex) echo "you.{1,3}ve hit your usage limit|usage limit has been reached" ;;
    antigravity) echo "resource_exhausted|quota exceeded" ;;
    *) echo "" ;;
  esac
}

# wake_time <provider> <model>: the wake epoch, or "backoff/unknown<TAB><why>"
wake_time() {
  local limits error latest=0 missing_reset=0 used reset kind what
  local -a args=("$1"); [ -n "$2" ] && args+=(--model "$2")
  error=$(mktemp) || return 1
  if ! limits=$(bash "$here/quota.sh" "${args[@]}" 2>"$error"); then
    printf 'unknown\t%s\n' "$(sed 's/^quota.sh: //' "$error" | head -1)"; rm -f "$error"; return 0
  fi
  rm -f "$error"
  while IFS=$'\t' read -r used reset kind what; do
    [[ "$used" =~ ^[0-9]+$ ]] && [ "$used" -ge 95 ] || continue
    if [ "$reset" = - ]; then missing_reset=1; continue; fi
    [[ "$reset" =~ ^[0-9]+$ ]] && [ "$reset" -gt "$now" ] && [ "$reset" -gt "$latest" ] && latest=$reset
  done <<< "${limits//$'\r'/}"
  if [ "$latest" -gt 0 ]; then echo $(( latest + 300 ))
  elif [ "$missing_reset" = 1 ]; then printf 'backoff\tthe %s limit is exhausted but its source gives no reset time\n' "$1"
  else printf 'unknown\tno %s limit at 95 %% or more in its source (the reading may be older than the stop)\n' "$1"; fi
}

# Share the provider's backoff counter and its lock with launch.sh.
backoff_time() (
  local lock="$folder/state/.launch.lock" counter="$folder/state/resume/$1.backoff"
  local count=0 delay tmp
  mkdir -p "$folder/state/resume" || return 1
  bash "$here/lock.sh" take "$lock" "${ORCHESTRATOR_LOCK_TIMEOUT:-60}" --pid "$$" || return 1
  trap 'bash "$here/lock.sh" drop "$lock" --pid "$$"' EXIT
  if [ -r "$counter" ]; then count=$(tr -d '\r\n' < "$counter"); fi
  case "$count" in
    1) delay=3600 ;; 2) delay=7200 ;; 3|4) delay=14400 ;;
    *)
      if [[ "$count" =~ ^[0-9]+$ ]] && [ "$count" -ge 3 ]; then count=4; delay=14400
      else count=0; delay=1800; fi ;;
  esac
  tmp=$(mktemp "$counter.XXXXXX") || return 1
  printf '%s\n' "$(( count + 1 ))" > "$tmp" && mv -f "$tmp" "$counter" || { rm -f "$tmp"; return 1; }
  echo $(( now + delay ))
)

# schedule <task> <provider> <epoch>: queue the task's one wake with resume.sh; prints the record
schedule() {
  local out rc
  out=$(bash "$here/resume.sh" "$folder" --provider "$2" "$(iso_of "$3")" bash "$here/continuation.sh" wake "$folder" "$1" 2>&1); rc=$?
  if [ "$rc" = 0 ]; then
    echo "scheduled $(printf '%s\n' "$out" | sed -n 's/^resume-at: //p' | head -1) ($(printf '%s\n' "$out" | sed -n 's/^resume-automation: //p' | head -1))"
  else
    echo "failed: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)"
  fi
  return "$rc"
}

# drop_wake <task> <provider>: remove the task's queued wake, unless resume.sh is running it
drop_wake() {
  [ -z "${ORCHESTRATOR_RESUME_QUOTA:-}" ] || return 0
  bash "$here/resume.sh" "$folder" --provider "$2" --drop bash "$here/continuation.sh" wake "$folder" "$1"
}

# orca.sh disables Git Bash's automatic path conversion for Orca's arguments.
absolute_path() {
  local path=${1//$'\r'/}
  path=${path//\\//}
  case "$path" in
    /*)
      if command -v cygpath >/dev/null 2>&1; then cygpath -am -- "$path"
      else printf '%s\n' "$path"; fi ;;
    [a-zA-Z]:/*) printf '%s\n' "$path" ;;
    *) printf '%s/%s\n' "${2%/}" "$path" ;;
  esac
}

save_argv() {
  local cwd i arg saved
  local -a start=("$@")
  cwd=$(pwd -W 2>/dev/null || pwd) || return 1
  for ((i=0; i<${#start[@]}; i++)); do
    arg=${start[i]}
    case "$arg" in
      --) break ;;
      --spec-file)
        i=$((i + 1))
        [ -z "${start[i]:-}" ] || start[i]=$(absolute_path "${start[i]}" "$cwd") || return 1 ;;
      --spec-file=?*)
        start[i]="--spec-file=$(absolute_path "${arg#*=}" "$cwd")" || return 1 ;;
      --worktree)
        i=$((i + 1))
        case "${start[i]:-}" in
          path:?*) start[i]="path:$(absolute_path "${start[i]#path:}" "$cwd")" || return 1 ;;
        esac ;;
      --worktree=path:?*)
        start[i]="--worktree=path:$(absolute_path "${arg#--worktree=path:}" "$cwd")" || return 1 ;;
      --prompt|--spec|--task-title|--task|--retry-of|--retry-request|--agent|--model|--effort|--terminal)
        i=$((i + 1)) ;;
    esac
  done
  printf -v saved '%q ' "${start[@]}"
  printf '%s\n' "${saved% }"
}

hit() {
  local task="" dispatch="" session="" terminal="" agent="" model="" worktree="" step="" done_="" next=""
  local -a identity=()
  while [ $# -ge 2 ]; do
    case "$1" in
      --task) task=$2 ;; --dispatch) dispatch=$2 ;; --terminal) terminal=$2 ;; --agent) agent=$2 ;;
      --session) session=${2%$'\r'} ;;
      --model) model=$2 ;; --worktree) worktree=$2 ;; --step) step=$2 ;; --done) done_=$2 ;; --next) next=$2 ;;
      --) break ;;
      *) usage ;;
    esac
    shift 2
  done
  [ $# -ge 2 ] && [ "$1" = -- ] && [ -n "$task" ] && [ -n "$agent" ] && [ -n "$next" ] || usage
  if [ -n "$session" ]; then
    [ -z "$dispatch" ] && valid_session_id "$session" || usage
    identity=(session "$session")
    case "$worktree" in
      path:?*) worktree="path:$(absolute_path "${worktree#path:}" "$(pwd -W 2>/dev/null || pwd)")" || exit 1 ;;
    esac
  else
    [ -n "$dispatch" ] || usage
    identity=(dispatch "$dispatch")
  fi
  shift
  valid_task "$task"
  local file argv hits=1 reading resets wake rc=0 epoch status current_dispatch previous_dispatch
  local current_session previous_session
  take_lock "$task" 60 || exit 1
  file=$(checkpoint_of "$task")
  if [ -f "$file" ]; then
    status=$(value "$file" status)
    current_session=$(value "$file" session)
    previous_session=$(value "$file" previous_session)
    if [ "$status" = awaiting_session ]; then
      resolve_pending_session "$file"
      case $? in
        0)
          current_session=$(value "$file" session)
          if [ "${session#orca_session_id:}" != "${current_session#orca_session_id:}" ]; then
            echo "hit: ignoring stale session for $task"
            exit 0
          fi ;;
        1) ;; # Both inventories confirmed that the replacement is gone.
        *) echo "continuation.sh: the replacement pane for $task still needs reconciliation" >&2; exit 1 ;;
      esac
    elif [ "$status" = resuming ] && [ -n "$(value "$file" launch_retry)" ]; then
      reconcile_launch "$file" "$task"; exit 1
    elif [ "${current_session#orca_session_id:}" = pending ]; then
      echo "continuation.sh: reconcile the pending session for $task in Orca before retrying" >&2; exit 1
    fi
    if [ -n "$previous_session" ] && [ "${session#orca_session_id:}" = "${previous_session#orca_session_id:}" ]; then
      echo "hit: ignoring stale session for $task"
      exit 0
    fi
    [ -z "$previous_session" ] || identity+=(previous_session "$previous_session")
    current_dispatch=$(value "$file" dispatch)
    previous_dispatch=$(value "$file" previous_dispatch)
    if [ -n "$dispatch" ] && { [ "$dispatch" = "$previous_dispatch" ] ||
       { [ "$dispatch" != "$current_dispatch" ] && [ "$status" = resumed ]; }; }; then
      echo "hit: ignoring stale dispatch $dispatch for $task"
      exit 0
    fi
    [ -z "$previous_dispatch" ] || identity+=(previous_dispatch "$previous_dispatch")
    hits=$(( $(value "$file" hits) + 1 ))
  fi
  argv=$(save_argv "$@") || exit 1
  reading=$(wake_time "$agent" "$model") || exit 1
  write_checkpoint "$file" task "$task" status paused "${identity[@]}" terminal "$terminal" \
    agent "$agent" model "$model" folder "$folder" worktree "$worktree" argv "$argv" \
    step "$step" done "$done_" next "$next" hit_at "$(iso_of "$now")" hits "$hits" || exit 1
  case "$reading" in
    unknown$'\t'*)
      resets="unknown: ${reading#*$'\t'}"
      wake="unknown: no wake scheduled; woken by the next orchestrator start (reload.sh lists it) or by the user" ;;
    backoff$'\t'*)
      resets="unknown: ${reading#*$'\t'}"
      epoch=$(backoff_time "$agent") || exit 1
      wake=$(schedule "$task" "$agent" "$epoch") || rc=1 ;;
    *)
      resets=$(iso_of "$(( reading - 300 ))") || exit 1
      wake=$(schedule "$task" "$agent" "$reading") || rc=1 ;;
  esac
  set_fields "$file" resets_at "$resets" wake "$wake" || exit 1
  echo "checkpoint: $file"; echo "resets-at: $resets"; echo "wake: $wake"
  [ "$rc" = 0 ] || echo "continuation.sh: the wake was not scheduled; it is queued only if resume.sh kept the line (see its reset-at: ... (not queued) output above)" >&2
  exit "$rc"
}

# orca_read [--keep-error] <args...>: the answer as json-fields lines
orca_read() {
  local answer rc keep_error=0
  local -a deadline=()
  if [ "$1" = --keep-error ]; then keep_error=1; shift; fi
  if command -v timeout >/dev/null 2>&1; then deadline=(timeout 30)
  elif command -v gtimeout >/dev/null 2>&1; then deadline=(gtimeout 30); fi
  answer=$("${deadline[@]}" bash "$here/orca.sh" "$folder" --whole "$@"); rc=$?
  [ "$rc" = 0 ] || [ "$keep_error" = 1 ] || return 1
  printf '%s\n' "$answer" | awk -f "$here/json-fields.awk" || return 1
  return "$rc"
}
field() {
  printf '%s\n' "$1" | awk -F '\t' -v path="$2" -v type="${3:-string}" '$1 == path && $2 == type { print $3; exit }'
}

# task_completed <worker-show fields>: Orca reports the dispatch's task completed or cancelled
task_completed() {
  local run task listing status
  run=$(field "$1" /result/runId); task=$(field "$1" /result/taskId)
  [ -n "$run" ] && [ -n "$task" ] || return 1
  listing=$(orca_read orchestration task-list --run "$run") || return 2
  [ "$(field "$listing" /ok literal)" = true ] || return 2
  status=$(printf '%s\n' "$listing" | awk -F '\t' -v task="$task" '
    $1 ~ /^\/result\/tasks\/[0-9]+\/(id|status)$/ { split($1, p, "/"); rows[p[4],p[5]] = $3; seen[p[4]] = 1 }
    END { for (i in seen) if (rows[i,"id"] == task) print rows[i,"status"] }')
  case "$status" in completed|cancelled|canceled) return 0 ;; *) return 1 ;; esac
}

terminal_listed() {
  local terminals
  [ -n "$1" ] || return 1
  terminals=$(orca_read terminal list) || return 1
  [ "$(field "$terminals" /ok literal)" = true ] || return 1
  printf '%s\n' "$terminals" | awk -F '\t' -v handle="$1" '
    $1 ~ /^\/result\/terminals\/[0-9]+\/handle$/ && $3 == handle { found = 1 } END { exit !found }'
}

# terminal_status <handle> [<pane> [<worktree>]]: 0 listed, 1 absent, 2 unavailable or incomplete
terminal_status() {
  local terminals
  local -a args=(terminal list)
  [ -z "${3:-}" ] || args+=(--worktree "$3")
  terminals=$(orca_read "${args[@]}") || return 2
  [ "$(field "$terminals" /ok literal)" = true ] || return 2
  HANDLE="$1" PANE="${2:-}" awk -F '\t' '
    $1 == "/result/terminals" && $2 == "[" { array = 1 }
    $1 == "/result/truncated" && $3 == "true" { truncated = 1 }
    $1 ~ /^\/result\/terminals\/[0-9]+\/(handle|tabId|leafId)$/ && $2 == "string" {
      split($1, path, "/"); rows[path[4],path[5]] = $3; seen[path[4]] = 1
    }
    END {
      for (i in seen) {
        if (ENVIRON["HANDLE"] != "" && rows[i,"handle"] == ENVIRON["HANDLE"]) exit 0
        if (ENVIRON["PANE"] != "" && rows[i,"tabId"] ":" rows[i,"leafId"] == ENVIRON["PANE"]) exit 0
      }
      exit (array && !truncated ? 1 : 2)
    }' <<< "$terminals"
}

# rearm <file> <task> <provider> <epoch> [<resets> [<reason>]]: schedule one new wake
rearm() {
  local iso wake resets=${5:-} reason=${6:-the $3 limit is still exhausted}
  iso=$(iso_of "$4") || exit 1
  [ -n "$resets" ] || resets=$(iso_of "$(( $4 - 300 ))") || exit 1
  if [ -n "${ORCHESTRATOR_RESUME_QUOTA:-}" ]; then
    printf '%s\n' "$iso" > "$ORCHESTRATOR_RESUME_QUOTA" || exit 1
    set_fields "$1" resets_at "$resets" wake "scheduled $iso (rearmed by resume.sh)" || exit 1
    echo "rearmed: $reason; resume.sh reschedules this wake for $iso"; exit 3
  fi
  wake=$(schedule "$2" "$3" "$4"); local rc=$?
  set_fields "$1" resets_at "$resets" wake "$wake" || exit 1
  if [ "$rc" = 0 ]; then echo "rearmed: $reason; wake: $wake"
  else echo "continuation.sh: the wake could not be rearmed ($wake)" >&2; fi
  exit "$rc"
}

resume_spec() {
  local file=$1 task=$2 session
  session=$(value "$file" session)
  printf 'Resume task %s from your files and the checkpoint.\n\n' "$task"
  if [ -z "$session" ]; then
    printf 'Your previous session (dispatch %s, terminal %s) stopped on the %s usage limit at %s and is gone.\n' \
      "$(value "$file" dispatch)" "$(value "$file" terminal)" "$(value "$file" agent)" "$(value "$file" hit_at)"
  fi
  printf 'Checkpoint (%s):\n- step: %s\n- done: %s\n- next: %s\n\n' "$file" \
    "$(value "$file" step)" "$(value "$file" done)" "$(value "$file" next)"
  printf 'Read your own notes and the branch first: they win over this checkpoint where they differ. Then carry on from "next". When the task is complete, report as your original specification says.\n'
}

# Decode the %q words into the caller's start array. Only complete ANSI-C literals
# go through Bash's parser. All other words are copied with escapes removed.
read_argv() {
  local rest=$1 token word
  local plain="([^[:space:]'\\\\]|\\\\.)+"
  local ansi="\\\$'([^'\\\\]|\\\\.)*'"
  local pattern="^($ansi|''|$plain)( |$)" escape='^([^\\]*)\\(.)(.*)$'
  [ -n "$rest" ] || return 1
  while [ -n "$rest" ]; do
    [[ "$rest" =~ $pattern ]] || return 1
    token=${BASH_REMATCH[1]}; rest=${rest:${#BASH_REMATCH[0]}}
    case "$token" in
      "\$'"*) eval "word=$token" || return 1 ;;
      "''") word="" ;;
      *)
        word=""
        while [[ "$token" =~ $escape ]]; do
          word+=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
          token=${BASH_REMATCH[3]}
        done
        word+=$token ;;
    esac
    start+=("$word")
  done
}

# Keep the original spec intact and give launch.sh a copy with the checkpoint appended.
append_checkpoint() {
  local file=$1 task=$2 spec="$store/$2.resume-spec.md" i arg source="" inline="" native tmp
  native=$(absolute_path "$spec") || return 1
  for ((i=0; i<${#start[@]}; i++)); do
    arg=${start[i]}
    case "$arg" in
      --spec-file|--spec-file=*)
        if [ "$arg" = --spec-file ]; then source=${start[i+1]:-}; start[i+1]=$native
        else source=${arg#*=}; start[i]="--spec-file=$native"; fi
        [ -n "$source" ] && [ -r "$source" ] || { echo "continuation.sh: cannot read the original spec for $task: $source" >&2; return 1; }
        break ;;
      --prompt|--spec)
        inline=${start[i+1]:-}; start[i]=--spec-file; start[i+1]=$native; break ;;
      --prompt=*|--spec=*) inline=${arg#*=}; start[i]="--spec-file=$native"; break ;;
      --) break ;;
      --task-title|--task|--retry-of|--retry-request|--agent|--model|--effort|--terminal|--worktree)
        i=$((i + 1)) ;;
    esac
  done
  if [ "$i" -ge "${#start[@]}" ] || [ "$arg" = -- ]; then
    start=("${start[@]:0:i}" --spec-file "$native" "${start[@]:i}")
  fi
  tmp=$(mktemp "$spec.XXXXXX") || return 1
  {
    if [ -n "$source" ]; then cat -- "$source" && printf '\n\n'
    elif [ -n "$inline" ]; then printf '%s\n\n' "$inline"; fi &&
    resume_spec "$file" "$task"
  } > "$tmp" && mv -f -- "$tmp" "$spec" || { rm -f -- "$tmp"; return 1; }
}

# Uses the caller's start array and sets its out variable.
start_from_checkpoint() {
  local file=$1 task=$2 refusal rc next epoch
  refusal=$(mktemp) || return 1
  if ! set_fields "$file" status resuming resuming_at "$(iso_of "$(date +%s)")"; then
    rm -f "$refusal"; return 1
  fi
  out=$(ORCHESTRATOR_RESUME_QUOTA="$refusal" bash "$here/launch.sh" "$folder" "${start[@]}"); rc=$?
  if [ "$rc" = 3 ] && [ -s "$refusal" ]; then
    IFS= read -r next < "$refusal"; rm -f "$refusal"
    set_fields "$file" status paused || return 1
    epoch=$(epoch_of "${next%$'\r'}") || return 1
    printf '%s\n' "$out"
    rearm "$file" "$task" "$(value "$file" agent)" "$epoch" "$(value "$file" resets_at)"
  fi
  rm -f "$refusal"
  return "$rc"
}

new_session() {
  local file=$1 task=$2 out rc reply receipt dispatch previous_dispatch
  local -a start=()
  if ! read_argv "$(value "$file" argv)"; then
    echo "continuation.sh: missing or invalid original worker-start arguments for $task: reconcile the checkpoint" >&2
    return 1
  fi
  append_checkpoint "$file" "$task" || return 1
  start_from_checkpoint "$file" "$task"; rc=$?
  receipt=$(printf '%s\n' "$out" | sed -n 's/^(whole answer: \(.*\))$/\1/p')
  if [ "$rc" = 0 ] && [ -r "$receipt" ] && reply=$(awk -f "$here/json-fields.awk" "$receipt") &&
     [ "$(field "$reply" /ok literal)" = true ]; then
    dispatch=$(field "$reply" /result/dispatchId)
  fi
  if [ -z "$dispatch" ]; then
    printf '%s\n' "$out"
    echo "continuation.sh: launch for $task gave no confirmed dispatch (exit $rc): reconcile before retrying" >&2
    return 1
  fi
  previous_dispatch=$(value "$file" dispatch)
  set_fields "$file" status resumed previous_dispatch "$previous_dispatch" dispatch "$dispatch" \
    terminal "$(field "$reply" /result/terminal)" resumed "new session $(iso_of "$(date +%s)")" wake done || return 1
  if [[ "$previous_dispatch" =~ ^[A-Za-z0-9_.-]+$ ]] && [ "$previous_dispatch" != "$dispatch" ]; then
    rm -f -- "$folder/state/launches/$previous_dispatch.argv" || return 1
  fi
  printf '%s\n' "$out"
}

independent_worktree() {
  local file=$1 i arg selector
  local -a start=()
  selector=$(value "$file" worktree)
  if [ -n "$selector" ]; then printf '%s\n' "$selector"; return; fi
  read_argv "$(value "$file" argv)" || return 1
  for ((i=0; i<${#start[@]}; i++)); do
    arg=${start[i]}
    case "$arg" in
      --worktree) printf '%s\n' "${start[i+1]:-}"; return ;;
      --worktree=*) printf '%s\n' "${arg#*=}"; return ;;
      --agent|--spec-file|--prompt|--model|--effort|--provider) i=$((i + 1)) ;;
    esac
  done
}

# Resolve a recorded replacement pane. Exit 1 only when both inventories confirm absence.
resolve_pending_session() {
  local file=$1 pane terminal selector id inventory
  local -a args=(agent list)
  pane=$(value "$file" pane)
  terminal=$(value "$file" terminal)
  [ -n "$pane" ] && [ -n "$terminal" ] || return 2
  selector=$(independent_worktree "$file") || return 2
  id=$(bash "$here/session.sh" pane "$pane" "$selector")
  case $? in
    0)
      valid_session_id "$id" && set_fields "$file" status paused session "$id" || return 2
      return 0 ;;
    1) ;;
    *) return 2 ;;
  esac
  terminal_status "$terminal" "$pane" "$selector"
  [ "$?" = 1 ] || return 2
  # session.sh pane skips rows without IDs. A listed pane without an ID still counts as present.
  [ -z "$selector" ] || args+=(--worktree "$selector")
  inventory=$(orca_read "${args[@]}") || return 2
  [ "$(field "$inventory" /ok literal)" = true ] || return 2
  PANE="$pane" awk -F '\t' '
    $1 == "/result/agents" && $2 == "[" { array = 1 }
    $1 == "/result/truncated" && $3 == "true" { truncated = 1 }
    $1 ~ /^\/result\/agents\/[0-9]+\/paneKey$/ && $2 == "string" && $3 == ENVIRON["PANE"] { found = 1 }
    END { exit (array && !truncated && !found ? 1 : 2) }' <<< "$inventory"
}

reconcile_launch() {
  local file=$1 task=$2 retry
  echo "continuation.sh: reconcile the launch for $task attempted at $(value "$file" resuming_at) before retrying" >&2
  retry=$(value "$file" launch_retry)
  [ -z "$retry" ] || printf '%s\n' "$retry" >&2
}

defer_session_lookup() {
  local file=$1 task=$2 resets epoch
  resets=$(value "$file" resets_at)
  epoch=$(date +%s) || exit 1
  rearm "$file" "$task" "$(value "$file" agent)" "$(( epoch + 60 ))" "${resets:-unknown}" \
    "the replacement session ID for $task still needs reconciliation"
}

new_independent_session() {
  local file=$1 task=$2 session=$3 out rc id terminal pane operation retry
  local -a start=()
  if ! read_argv "$(value "$file" argv)"; then
    echo "continuation.sh: missing or invalid independent launch arguments for $task" >&2
    return 1
  fi
  start=(--independent "${start[@]}")
  append_checkpoint "$file" "$task" || return 1
  start_from_checkpoint "$file" "$task"; rc=$?
  out=${out//$'\r'/}
  printf '%s\n' "$out"
  id=$(printf '%s\n' "$out" | sed -n 's/^session-id: \([^ ]*\).*$/\1/p')
  read -r terminal pane operation < <(printf '%s\n' "$out" | sed -n 's/^session: term=\([^ ]*\) pane=\([^ ]*\) op=\([^ ]*\)$/\1 \2 \3/p')
  if [ "$rc" != 0 ] || [ -z "$terminal" ] || [ -z "$pane" ] || [ -z "$operation" ]; then
    retry=$(sed -n '/^Retry from the same directory and host: .* --retry-launch /p' <<< "$out")
    [ -z "$retry" ] || set_fields "$file" launch_retry "$retry" || return 1
    echo "continuation.sh: launch for $task gave no confirmed independent session (exit $rc): reconcile before retrying" >&2
    return 1
  fi
  if [ "$id" = pending ]; then
    set_fields "$file" status awaiting_session previous_session "$session" session '' \
      terminal "$terminal" pane "$pane" operation "$operation" || return 1
    defer_session_lookup "$file" "$task"
  fi
  if ! valid_session_id "$id"; then
    echo "continuation.sh: launch for $task gave an invalid independent session ID: reconcile before retrying" >&2
    return 1
  fi
  set_fields "$file" status resumed previous_session "$session" session "$id" terminal "$terminal" \
    resumed "new session $(iso_of "$(date +%s)")" wake done
}

session_terminal() {
  local session=$1 selector=$2 pane terminals
  local -a args=(terminal list)
  pane=$(bash "$here/session.sh" pane-for-id "$session" "$selector") || return 1
  [ -z "$selector" ] || args+=(--worktree "$selector")
  terminals=$(orca_read "${args[@]}") || return 1
  [ "$(field "$terminals" /ok literal)" = true ] || return 1
  PANE="$pane" awk -F '\t' '
    $1 ~ /^\/result\/terminals\/[0-9]+\/(handle|tabId|leafId)$/ && $2 == "string" {
      split($1, path, "/")
      rows[path[4],path[5]] = $3
      seen[path[4]] = 1
    }
    END {
      for (i in seen) {
        if (rows[i,"tabId"] ":" rows[i,"leafId"] == ENVIRON["PANE"] &&
            rows[i,"handle"] ~ /^term_[A-Za-z0-9_.-]+$/) {
          handle = rows[i,"handle"]
          matches++
        }
      }
      if (matches != 1) exit 1
      print handle
    }' <<< "$terminals"
}

mail_checkpoint() {
  local task=$1 session=$2 selector=$3 body=$4 sent rc handle
  local -a mail=(--type dispatch --subject "[$task] continue" --body-file "$body")
  sent=$(orca_read --keep-error orchestration send --to "orca_session_id:${session#orca_session_id:}" "${mail[@]}")
  rc=$?
  if [ "$rc" != 0 ] && [ "$(field "$sent" /error/code)" = session_caller_terminal_agent ]; then
    handle=$(session_terminal "$session" "$selector") || return 1
    sent=$(orca_read orchestration send --to "$handle" "${mail[@]}")
    rc=$?
  fi
  [ "$rc" = 0 ] && [ "$(field "$sent" /ok literal)" = true ] &&
    [ "$(field "$sent" /result/delivery)" != follow_up ] &&
    [ "$(field "$sent" /delivery)" != follow_up ]
}

wake_independent() {
  local file=$1 task=$2 session=$3 session_listed=$4 selector body native
  selector=$(independent_worktree "$file") || return 1
  if [ "$session_listed" != 1 ]; then
    bash "$here/session.sh" alive "$session" "$selector"
    case $? in
      0) ;;
      1)
        new_independent_session "$file" "$task" "$session" || return 1
        echo "wake: $task resumed in a new independent session from the checkpoint"
        return 0 ;;
      *)
        echo "continuation.sh: could not verify independent session $session for $task: reconcile before retrying" >&2
        return 1 ;;
    esac
  fi
  body=$(mktemp "$store/$task.continue.XXXXXX") || return 1
  if ! native=$(absolute_path "$body") || ! resume_spec "$file" "$task" > "$body" ||
     ! set_fields "$file" status resuming resuming_at "$(iso_of "$(date +%s)")"; then
    rm -f "$body"
    return 1
  fi
  if ! mail_checkpoint "$task" "$session" "$selector" "$native"; then
    rm -f "$body"
    echo "continuation.sh: mail to independent session $session for $task was not confirmed: reconcile before retrying" >&2
    return 1
  fi
  rm -f "$body"
  set_fields "$file" status resumed resumed "same session $(iso_of "$(date +%s)")" wake done || return 1
  echo "wake: $task resumed by mail in independent session $session"
}

send_continue() {
  local file=$1 task=$2 terminal=$3 body native sent
  body=$(mktemp "$store/$task.continue.XXXXXX") || return 1
  if native=$(absolute_path "$body") &&
     printf 'Continue where you left off. Next: %s.\n' "$(value "$file" next)" > "$body" &&
     sent=$(orca_read orchestration send --to "$terminal" --type status --subject "[$task] continue" --body-file "$native"); then
    rm -f "$body"
  else
    rm -f "$body"
    echo "continuation.sh: the send to $terminal for $task failed or returned invalid JSON" >&2
    return 1
  fi
  # Delivered means exit 0, JSON boolean "ok": true, and no "delivery": "follow_up" in the result.
  if [ "$(field "$sent" /ok literal)" != true ]; then
    echo "continuation.sh: the send to $terminal for $task did not return ok: true" >&2
    return 1
  fi
  if [ "$(field "$sent" /result/delivery)" = follow_up ] || [ "$(field "$sent" /delivery)" = follow_up ]; then
    echo "continuation.sh: the send to $terminal for $task returned delivery: follow_up" >&2
    return 1
  fi
}

wake() {
  [ $# = 1 ] || usage
  local task=$1 file agent status reading epoch dispatch shown liveness terminal session session_listed=0
  valid_task "$task"
  take_lock "$task" 0
  case $? in
    0) ;;
    2) echo "wake: another wake holds $store/$task.lock"; exit 0 ;;
    *) exit 1 ;;
  esac
  file=$(checkpoint_of "$task")
  if [ ! -f "$file" ]; then echo "wake: no checkpoint for $task: it is complete or already cleared"; exit 0; fi
  agent=$(value "$file" agent)
  status=$(value "$file" status)
  case "$status" in
    resumed)
      echo "wake: $task was already resumed ($(value "$file" resumed)): only the wake is cleaned up"
      set_fields "$file" wake done || exit 1
      drop_wake "$task" "$agent"; exit $? ;;
    resuming)
      reconcile_launch "$file" "$task"; exit 1 ;;
  esac
  if [ "$status" = awaiting_session ] || [ -n "$(value "$file" pane)" ]; then
    resolve_pending_session "$file"
    case $? in
      0) session_listed=1 ;;
      1)
        set_fields "$file" status paused session "$(value "$file" previous_session)" pane '' operation '' || exit 1 ;;
      *) defer_session_lookup "$file" "$task" ;;
    esac
  fi
  reading=$(wake_time "$agent" "$(value "$file" model)") || exit 1
  case "$reading" in
    [0-9]*) rearm "$file" "$task" "$agent" "$reading" ;;
    backoff$'\t'*)
      epoch=$(backoff_time "$agent") || exit 1
      rearm "$file" "$task" "$agent" "$epoch" "unknown: ${reading#*$'\t'}" ;;
  esac
  session=$(value "$file" session)
  if [ -n "$session" ]; then
    if ! valid_session_id "$session"; then
      echo "continuation.sh: reconcile the independent session ID for $task in Orca before retrying" >&2; exit 1
    fi
    wake_independent "$file" "$task" "$session" "$session_listed" || exit 1
    drop_wake "$task" "$agent"; exit $?
  fi
  dispatch=$(value "$file" dispatch)
  if ! shown=$(orca_read orchestration worker-show --dispatch "$dispatch") ||
     [ "$(field "$shown" /ok literal)" != true ] ||
     [ -z "$(field "$shown" /result/liveness)" ]; then
    echo "continuation.sh: worker-show for $dispatch ($task) failed or returned no valid liveness" >&2
    exit 1
  fi
  task_completed "$shown"
  case $? in
    0)
      echo "wake: Orca reports the task of $task completed: clearing the checkpoint and wake"
      drop_wake "$task" "$agent" && rm -f "$file" "$store/$task.resume-spec.md"; exit $? ;;
    2) echo "continuation.sh: could not read the task status of $task" >&2; exit 1 ;;
  esac
  liveness=$(field "$shown" /result/liveness)
  state=$(field "$shown" /result/state)
  # "unverifiable" is never "gone" by itself: Orca could not tell, and a live session can be
  # unverifiable too (a second session would be a duplicate).
  #   live                                  -> deliver to its listed terminal
  #   unverifiable, terminal still listed   -> exit 1, reconcile
  #   unverifiable, terminal not listed, state abandoned|failed|cancelled|exited -> gone
  #   unverifiable otherwise                -> exit 1, reconcile
  #   any other value (exited, ...)         -> gone
  # A failed terminal list is exit 1, never gone.
  terminal=$(field "$shown" /result/terminal)
  [ -n "$terminal" ] || terminal=$(value "$file" terminal)
  if [ "$liveness" = unverifiable ]; then
    terminal_status "$terminal"; listed=$?
    if [ "$listed" = 2 ]; then
      echo "continuation.sh: could not list the terminals to judge $task: reconcile before retrying" >&2; exit 1
    fi
    if [ "$listed" = 0 ]; then
      echo "reconcile: $task is unverifiable and its terminal is still listed" >&2; exit 1
    fi
    case "$state" in
      abandoned|failed|cancelled|exited) liveness=gone ;;
      *) echo "reconcile: $task is unverifiable (state: ${state:-unknown}) and cannot be called gone" >&2; exit 1 ;;
    esac
  fi
  if [ "$liveness" = live ]; then
    terminal=$(field "$shown" /result/terminal)
    [ -n "$terminal" ] || terminal=$(value "$file" terminal)
    if ! terminal_listed "$terminal"; then
      echo "continuation.sh: the dispatch of $task is live but its terminal is not listed: reconcile it before retrying" >&2
      exit 1
    fi
    send_continue "$file" "$task" "$terminal" || exit 1
    set_fields "$file" status resumed resumed "same session $(iso_of "$(date +%s)")" wake done || exit 1
    echo "wake: $task resumed in its own session"
  else
    new_session "$file" "$task" || exit 1
    echo "wake: $task resumed in a new session from the checkpoint"
  fi
  drop_wake "$task" "$agent"
}

finish() {
  [ $# = 1 ] || usage
  local task=$1 file
  valid_task "$task"
  take_lock "$task" 60 || exit 1
  file=$(checkpoint_of "$task")
  [ -f "$file" ] || { echo "done: no checkpoint for $task"; exit 0; }
  drop_wake "$task" "$(value "$file" agent)" || exit 1
  rm -f "$file" "$store/$task.resume-spec.md" || exit 1
  echo "done: the checkpoint and the pending wake of $task are cleared"
}

show() {
  [ $# = 0 ] || usage
  local file
  for file in "$store"/*.tsv; do
    [ -f "$file" ] || continue
    printf -- '- %s, %s (%s, %s hit(s)): resets %s; wake %s; next: %s\n' "$(value "$file" task)" \
      "$(value "$file" status)" "$(value "$file" agent)" "$(value "$file" hits)" \
      "$(value "$file" resets_at)" "$(value "$file" wake)" "$(value "$file" next)"
  done
}

# scan: see the header. A worker that is running a turn is never matched. Orca has no field that
# says so plainly (orca-verify.md item 5), so "busy" is: activity is working, or a stage that is
# neither settled nor input_accepted; a missing stage and activity leave the decision to the text.
scan() {
  [ $# = 0 ] || usage
  local launches="$folder/state/launches" rec id agent model name term shown liveness activity stage state
  local text lines patterns task rc=0 listed answer
  local -a start
  for rec in "$launches"/*.argv; do
    [ -f "$rec" ] || continue
    id=$(value "$rec" dispatch); [ -n "$id" ] || id=$(basename "$rec" .argv)
    awk -F '\t' -v id="$id" '
      $1 == "dispatch" || $1 == "previous_dispatch" { sub(/\r$/, "", $2); if ($2 == id) found = 1 }
      END { exit !found }' "$store"/*.tsv 2>/dev/null &&
      continue
    agent=$(value "$rec" agent); model=$(value "$rec" model); name=$(value "$rec" name); term=$(value "$rec" terminal)
    if ! shown=$(orca_read orchestration worker-show --dispatch "$id") || [ "$(field "$shown" /ok literal)" != true ]; then
      echo "scan: could not read $id: skipped this time" >&2; continue
    fi
    task_completed "$shown"
    case $? in
      0) rm -f "$rec"; continue ;;
      2) echo "scan: could not read the task status of $id: skipped this time" >&2; continue ;;
    esac
    liveness=$(field "$shown" /result/liveness)
    activity=$(field "$shown" /result/activity); stage=$(field "$shown" /result/stage); state=$(field "$shown" /result/state)
    t=$(field "$shown" /result/terminal); [ -z "$t" ] || term=$t
    if [ "$liveness" != live ]; then
      terminal_status "$term"; listed=$?
      if [ "$listed" = 2 ]; then echo "scan: could not list the terminals for $id: skipped this time" >&2; continue; fi
      if [ "$listed" = 1 ]; then
        rm -f "$rec"; echo "scan: $id ended without a checkpoint"; continue
      fi
    fi
    [ "$activity" != working ] || continue
    case "$stage" in ''|settled|input_accepted) ;; *) continue ;; esac
    patterns=$(limit_patterns "$agent"); [ -n "$patterns" ] || continue
    [ -n "$term" ] || continue
    if ! answer=$(orca_read terminal read --terminal "$term") || [ "$(field "$answer" /ok literal)" != true ]; then
      echo "scan: could not read the terminal of $id: skipped this time" >&2; continue
    fi
    text=$(printf '%s\n' "$answer" | awk -F '\t' '$2 == "string" { s = $3; gsub(/\\r/, "", s); gsub(/\\n/, "\n", s); print s }' | tail -n 40)
    printf '%s\n' "$text" | grep -Eiq -- "$patterns" || continue
    task=$(printf '%s' "${name:-$id}" | tr -c 'A-Za-z0-9_.-' '_')
    start=()
    if ! read_argv "$(value "$rec" argv)"; then
      echo "scan: the recorded argv of $id is invalid: skipped" >&2; rc=1; continue
    fi
    echo "scan: $id stopped on its usage limit: hit $task"
    set -- --task "$task" --dispatch "$id" --terminal "$term" --agent "$agent"
    [ -z "$model" ] || set -- "$@" --model "$model"
    if ! ( bash "$here/continuation.sh" hit "$folder" "$@" --step "unknown (found by scan)" \
             --done "unknown (found by scan)" --next "continue the task from its spec and its last commit" -- "${start[@]}" ); then
      echo "scan: hit failed for $task ($id)" >&2; rc=1
    fi
    set --
  done
  exit "$rc"
}

case "$command" in
  hit) hit "$@" ;;
  wake) wake "$@" ;;
  done) finish "$@" ;;
  show) show "$@" ;;
  scan) scan "$@" ;;
  *) usage ;;
esac
