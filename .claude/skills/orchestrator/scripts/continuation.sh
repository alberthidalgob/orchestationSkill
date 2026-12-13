#!/usr/bin/env bash
# continuation.sh: carry on a task that a usage limit stopped mid-work (references/usage-limits.md,
# "When the usage limit stops everything" and "Resuming on its own").
#
#   continuation.sh hit  <folder> --task T --dispatch D --terminal H --agent A [--model M]
#                        [--worktree W] --step S --done X --next N [-- <worker-start arguments...>]
#   continuation.sh hit  <folder> --task T --session ID --agent A [--model M]
#                        [--terminal H] [--pane P]
#                        [--worktree W] --step S --done X --next N -- <independent launch arguments...>
#   continuation.sh wake <folder> <task>
#   continuation.sh scan <folder>
#   continuation.sh done <folder> <task>
#   continuation.sh show <folder>
#
# The orchestrator that sees the stop writes the checkpoint in its own <folder>. A stopped
# session that can still run `hit` can write it using that orchestrator's folder.
# The checkpoint is <folder>/state/continuation/<task>.tsv, one "key TAB value" per line, written
# atomically (a temporary file in the same folder, then a rename). Tabs and line breaks in a
# value become spaces. Writes hold the per-task lock. The argv field stores the original
# arguments with absolute spec and worktree paths for a replacement.
#
# hit   saves the session, checkpoint and original worker-start arguments (from the launch record
#       if a dispatch is given without argv), reads the provider's
#       limit with quota.sh and schedules one wake at the latest reset of the limits at 95 % or
#       more, plus 5 minutes, or with backoff when an exhausted limit gives no reset. The wake is
#       `continuation.sh wake <folder> <task>` in the owner's resume queue for that provider
#       (resume.sh, which keeps one queue and one Orca automation per provider and never queues a
#       line twice). A second hit of the same dispatch reuses the checkpoint, even under a
#       different task name. Older duplicates are superseded and their queued wakes dropped.
#       A stale dispatch cannot replace a checkpoint for a resumed task.
#       No exhausted window found: no wake is scheduled; "wake: unknown: <why>" is recorded, and the task is
#       woken by the next orchestrator start (reload.sh lists it) or by the user. Orca refused the
#       automation: "wake: failed: <why>" is recorded and the exit is 1; the wake is queued only if
#       resume.sh kept the line (its "reset-at: <ISO time> (not queued)" output says when it did not).
# wake  sends the next step to the original session when its dispatch is live and its terminal
#       is listed. A successful read of a dispatch that is no longer live allows one new session
#       through launch.sh, which retires the previous dispatch's launch record once the replacement
#       is recorded. The checkpoint counts failures before Orca in prestart_failures. A permanent
#       failure or a third transient failure leaves it paused and counts as a failed replay.
#       A wake that finds no checkpoint, a superseded one, a task already resumed, or a completed
#       or cancelled task only cleans up. Failed inventory
#       reads and live dispatches missing from the terminal list require reconciliation. An
#       unverifiable dispatch counts as gone only with an absent terminal and terminal state
#       (abandoned, failed, cancelled or exited). A send must have ok: true with no follow_up.
#       The replacement uses <task>.resume-spec.md in the checkpoint folder. Legacy checkpoints
#       without argv and unconfirmed launches require reconciliation.
#       A wake that finds the limit still at 95 % or more rearms at the reset or with backoff
#       if there is no reset time. An unreadable quota defers the wake by an hour. Under resume.sh --run it
#       hands the new time back (exit 3), otherwise it queues it.
#       For an independent sub, send the checkpoint to its listed session ID. If the ID is absent,
#       check its recorded terminal or pane and send there if it is still live. A confirmed exit
#       or two complete inventories without the session allow a new launch. If Orca explicitly refuses terminal
#       session ID mail before sending, resolve the same session's current pane and use its handle.
#       An independent launch awaiting its ID keeps its terminal, pane and operation receipt.
#       The next wake or hit looks up the ID by pane. Wakes rearm while the receipt is unresolved.
#       Two wakes at once: the second finds the task's lock held and does nothing.
# scan  finds workers stopped on a usage limit that never ran `hit` themselves: for each
#       state/launches/<dispatch>.argv (written by launch.sh) without an existing checkpoint,
#       it reads the worker
#       (worker-show) and, when the worker is not busy, the last 40 lines of its terminal; a limit
#       message of its agent (limit_patterns below) runs `hit` with the recorded argv and task
#       title or ID (falling back to the worker name). A record of a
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
shopt -s dotglob

valid_task() { [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "continuation.sh: not a task id: $1" >&2; exit 2; }; }
valid_session_id() { [[ "${1#orca_session_id:}" =~ ^[A-Za-z0-9_.-]+$ && "${1#orca_session_id:}" != pending ]]; }
checkpoint_of() { printf '%s/%s.tsv' "$store" "$1"; }
value() { awk -F '\t' -v key="$2" '$1 == key { sub(/\r$/, ""); print substr($0, length(key) + 2); exit }' "$1"; }
write_field() {
  local text=${2//$'\t'/ }
  text=${text//$'\r'/ }
  printf '%s\t%s\n' "$1" "${text//$'\n'/ }"
}

# write_checkpoint <file> <key> <value> ...: the whole record, replaced in one rename
write_checkpoint() {
  local file=$1 tmp; shift
  tmp=$(mktemp "$file.XXXXXX") || return 1
  while [ $# -ge 2 ]; do write_field "$1" "$2"; shift 2; done > "$tmp" &&
    mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

# set_fields <file> <key> <value> ...: the record with these keys changed, in one rename
set_fields() {
  local file=$1 tmp; shift
  local i
  local -a pairs=("$@")
  for ((i=0; i<${#pairs[@]}; i+=2)); do
    if [ "${pairs[i]}" = status ]; then
      pairs+=(status_at "$(iso_of "$(date +%s)")")
      break
    fi
  done
  tmp=$(mktemp "$file.XXXXXX") || return 1
  {
    awk -F '\t' -v keys="$(for ((i=0; i<${#pairs[@]}; i+=2)); do printf '%s\n' "${pairs[i]}"; done)" '
      BEGIN { n = split(keys, k, "\n"); for (i = 1; i <= n; i++) drop[k[i]] = 1 }
      !($1 in drop)' "$file" &&
    for ((i=0; i<${#pairs[@]}; i+=2)); do write_field "${pairs[i]}" "${pairs[i+1]}"; done
  } > "$tmp" && mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

lock_dir=""; dispatch_lock=""
release_dispatch_lock() {
  [ -n "$dispatch_lock" ] || return 0
  bash "$here/lock.sh" drop "$dispatch_lock" --pid "$$" && dispatch_lock=""
}
release_task_lock() {
  [ -n "$lock_dir" ] || return 0
  bash "$here/lock.sh" drop "$lock_dir" --pid "$$" && lock_dir=""
}
release() {
  release_task_lock
  release_dispatch_lock
}
trap release EXIT
trap 'exit 1' HUP INT TERM
# Alternate checkpoint names must agree on the winner even when a replacement starts.
take_dispatch_lock() {
  mkdir -p "$store" && bash "$here/lock.sh" take "$store/.dispatches" 60 --pid "$$" || return 1
  dispatch_lock="$store/.dispatches"
}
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

take_wake_lock() {
  take_lock "$1" 0
  case $? in
    0) ;;
    2) echo "wake: another wake holds $store/$1.lock"; exit 0 ;;
    *) exit 1 ;;
  esac
}

iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
epoch_of() { date -d "$1" +%s 2>/dev/null || date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s; }
now=$(date +%s)

# The limit messages of each agent, one extended regex per agent, matched case-insensitively
# against the last lines of a worker's terminal by `scan`. ADD OR FIX A STRING HERE ONLY.
# On 2026-11-26, Claude Code transcripts confirmed the real stop text "Usage limit reached".
# The other Claude patterns and both Codex patterns remain unverified in the local transcripts.
# The Antigravity patterns remain unverified. Agents without a pattern are skipped by scan.
limit_patterns() {
  case "$1" in
    claude) echo "usage limit reached|[0-9]+-hour limit reached|weekly limit reached|you.{1,3}ve hit your limit|limit reached .* resets" ;;
    codex) echo "you.{1,3}ve hit your usage limit|usage limit has been reached" ;;
    antigravity) echo "resource_exhausted|quota exceeded" ;;
    *) echo "" ;;
  esac
}

# wake_time <provider> <model>: the wake epoch, or "ready/backoff/unknown<TAB><why>"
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
  else printf 'ready\tno %s limit at 95 %% or more in its source (the reading may be older than the stop)\n' "$1"; fi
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

# Select the newest active checkpoint matching either dispatch while holding the dispatch lock.
# Old records have no status_at, so read the timestamp written by their last status change.
select_checkpoint() {
  local match changed winner_time="" task rows superseded=""
  local -a matches=() files=("$store"/*.tsv)
  selected_checkpoint=""
  [ -n "$1${2:-}" ] && [ -f "${files[0]}" ] || return 0
  rows=$(CURRENT="$1" PREVIOUS="${2:-}" awk -F '\t' '
    function matches(id) { return id != "" && (id == ENVIRON["CURRENT"] || id == ENVIRON["PREVIOUS"]) }
    function emit(   changed) {
      if (!(matches(row["dispatch"]) || matches(row["previous_dispatch"]))) return
      if (row["status"] == "superseded") { printf "superseded\t%s\n", file; return }
      changed = row["status_at"]
      if (changed == "" && row["status"] == "resumed") changed = substr(row["resumed"], length(row["resumed"]) - 19)
      if (changed == "" && row["status"] != "paused") changed = row["resuming_at"]
      if (changed == "") changed = row["hit_at"]
      printf "%s\t%s\n", (changed == "" ? "-" : changed), file
    }
    FNR == 1 { if (file != "") emit(); split("", row); file = FILENAME }
    { sub(/\r$/, ""); row[$1] = substr($0, length($1) + 2) }
    END { if (file != "") emit() }' "${files[@]}") || return 1
  while IFS=$'\t' read -r changed match; do
    [ -n "$match" ] || continue
    if [ "$changed" = superseded ]; then superseded=$match; continue; fi
    matches+=("$match")
    if [ -z "$selected_checkpoint" ] || [[ "$changed" > "$winner_time" ]] ||
       { [ "$changed" = "$winner_time" ] && [ "$match" -nt "$selected_checkpoint" ]; }; then
      selected_checkpoint=$match; winner_time=$changed
    fi
  done <<< "$rows"
  selected_checkpoint=${selected_checkpoint:-$superseded}
  for match in "${matches[@]}"; do
    [ "$match" != "$selected_checkpoint" ] || continue
    task=${match##*/}; task=${task%.tsv}
    set_fields "$match" status superseded wake done || return 1
    ORCHESTRATOR_RESUME_QUOTA= drop_wake "$task" "$(value "$match" agent)" || return 1
  done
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
  local task="" dispatch="" session="" terminal="" agent="" model="" worktree="" step="" done_="" next="" pane=""
  local -a identity=() start=()
  local from_scan=0
  if [ "${1:-}" = --scan ]; then from_scan=1; shift; fi
  while [ $# -ge 2 ]; do
    case "$1" in
      --task) task=$2 ;; --dispatch) dispatch=$2 ;; --terminal) terminal=$2 ;; --agent) agent=$2 ;;
      --session) session=${2%$'\r'} ;; --pane) pane=${2%$'\r'} ;;
      --model) model=$2 ;; --worktree) worktree=$2 ;; --step) step=$2 ;; --done) done_=$2 ;; --next) next=$2 ;;
      --) break ;;
      *) usage ;;
    esac
    shift 2
  done
  [ -n "$task" ] && [ -n "$agent" ] && [ -n "$next" ] || usage
  if [ $# -gt 0 ]; then [ "$1" = -- ] || usage; shift; fi
  if [ -n "$session" ]; then
    [ -z "$dispatch" ] && valid_session_id "$session" || usage
    identity=(session "$session")
    case "$worktree" in
      path:?*) worktree="path:$(absolute_path "${worktree#path:}" "$(pwd -W 2>/dev/null || pwd)")" || exit 1 ;;
    esac
  else
    [ -n "$dispatch" ] && [ -z "$pane" ] || usage
    identity=(dispatch "$dispatch")
  fi
  valid_task "$task"
  local file argv record hits=1 reading resets wake rc=0 epoch status current_dispatch previous_dispatch
  local current_session previous_session selected_checkpoint stamp previous_agent
  if [ $# -gt 0 ]; then
    argv=$(save_argv "$@") || exit 1
  else
    [[ "$dispatch" =~ ^[A-Za-z0-9_.-]+$ ]] || usage
    record="$folder/state/launches/$dispatch.argv"
    [ -r "$record" ] || usage
    argv=$(value "$record" argv)
    if ! read_argv "$argv"; then
      echo "hit: the recorded argv of $dispatch is invalid" >&2
      exit 1
    fi
  fi
  if [ -n "$dispatch" ]; then
    take_dispatch_lock && select_checkpoint "$dispatch" || exit 1
    if [ -n "$selected_checkpoint" ]; then
      # A scan has no worker notes. Keep a hit that arrived while the terminal was being read.
      [ "$from_scan" = 0 ] || exit 0
      task=${selected_checkpoint##*/}; task=${task%.tsv}
    fi
  fi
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
    elif [ "$status" = reconcile ] || [ -n "$(value "$file" launch_pending_at)" ] ||
         { [ "$status" = resuming ] && { [ -n "$dispatch" ] || [ -n "$(value "$file" launch_retry)" ]; }; }; then
      reconcile_launch "$file" "$task"; exit 1
    elif [ "${current_session#orca_session_id:}" = pending ]; then
      echo "continuation.sh: reconcile the pending session for $task in Orca before retrying" >&2; exit 1
    fi
    if [ -n "$previous_session" ] && [ "${session#orca_session_id:}" = "${previous_session#orca_session_id:}" ]; then
      echo "hit: ignoring stale session for $task"
      exit 0
    fi
    [ -z "$previous_session" ] || identity+=(previous_session "$previous_session")
    if [ -n "$session" ] && [ "${session#orca_session_id:}" = "${current_session#orca_session_id:}" ]; then
      [ -n "$terminal" ] || terminal=$(value "$file" terminal)
      if [ -z "$pane" ]; then
        pane=$(value "$file" session_pane); [ -n "$pane" ] || pane=$(value "$file" pane)
      fi
    fi
    current_dispatch=$(value "$file" dispatch)
    previous_dispatch=$(value "$file" previous_dispatch)
    if [ "$status" = superseded ] && [ -n "$dispatch" ] &&
       { [ "$dispatch" = "$current_dispatch" ] || [ "$dispatch" = "$previous_dispatch" ]; }; then
      echo "hit: ignoring superseded dispatch $dispatch for $task"
      exit 0
    fi
    if [ -n "$dispatch" ] && { [ "$dispatch" = "$previous_dispatch" ] ||
       { [ "$dispatch" != "$current_dispatch" ] && [ "$status" = resumed ]; }; }; then
      echo "hit: ignoring stale dispatch $dispatch for $task"
      exit 0
    fi
    [ -z "$previous_dispatch" ] || identity+=(previous_dispatch "$previous_dispatch")
    hits=$(( $(value "$file" hits) + 1 ))
    previous_agent=$(value "$file" agent)
  fi
  reading=$(wake_time "$agent" "$model") || exit 1
  [ -z "$pane" ] || identity+=(session_pane "$pane")
  if [ -n "$dispatch" ] && [ -n "$previous_agent" ] && [ "$previous_agent" != "$agent" ]; then
    drop_wake "$task" "$previous_agent" || exit 1
  fi
  stamp=$(iso_of "$(date +%s)") || exit 1
  write_checkpoint "$file" task "$task" status paused "${identity[@]}" terminal "$terminal" \
    agent "$agent" model "$model" folder "$folder" worktree "$worktree" argv "$argv" \
    step "$step" done "$done_" next "$next" hit_at "$stamp" status_at "$stamp" hits "$hits" || exit 1
  case "$reading" in
    ready$'\t'*|unknown$'\t'*)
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

# terminal_status <handle> [<pane> [<worktree> [handle]]]: 0 live, 1 gone, 2 unverifiable.
# With the final argument, print the current handle of the single matching live terminal.
terminal_status() {
  local terminals
  local -a args=(terminal list)
  [ -z "${3:-}" ] || args+=(--worktree "$3")
  terminals=$(orca_read "${args[@]}") || return 2
  [ "$(field "$terminals" /ok literal)" = true ] || return 2
  HANDLE="$1" PANE="${2:-}" OUTPUT="${4:-}" awk -F '\t' '
    $1 == "/result/terminals" && $2 == "[" { array = 1 }
    $1 == "/result/truncated" && $3 == "true" { truncated = 1 }
    $1 ~ /^\/result\/terminals\/[0-9]+\/(handle|tabId|leafId|state)$/ && $2 == "string" {
      split($1, path, "/"); rows[path[4],path[5]] = $3; seen[path[4]] = 1
    }
    END {
      for (i in seen) {
        if (!((ENVIRON["HANDLE"] != "" && rows[i,"handle"] == ENVIRON["HANDLE"]) ||
              (ENVIRON["PANE"] != "" && rows[i,"tabId"] ":" rows[i,"leafId"] == ENVIRON["PANE"]))) continue
        if (rows[i,"state"] == "exited") { exited = 1; continue }
        if (ENVIRON["OUTPUT"] == "") exit 0
        handle = rows[i,"handle"]
        matches++
      }
      if (matches > 1 || (matches == 1 && handle !~ /^term_[A-Za-z0-9_.-]+$/)) exit 2
      if (matches == 1) { print handle; exit 0 }
      if (exited) exit 1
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
  tmp=$(mktemp "$spec.XXXXXX") || before_start_failed "$file" "$task" 'could not create a temporary resume spec' "$(( now + 300 ))"
  {
    if [ -n "$source" ]; then cat -- "$source" && printf '\n\n'
    elif [ -n "$inline" ]; then printf '%s\n\n' "$inline"; fi &&
    resume_spec "$file" "$task"
  } > "$tmp" && mv -f -- "$tmp" "$spec" || { rm -f -- "$tmp"; return 1; }
}

# A retry time is supplied only for a transient failure. When replaying, rearm the
# first two transient failures ourselves and let resume.sh count subsequent failures.
before_start_failed() {
  local file=$1 task=$2 reason=$3 retry_at=${4:-} retry_kind=${5:-} failures resets=""
  failures=$(value "$file" prestart_failures)
  [[ "$failures" =~ ^[0-9]+$ ]] || failures=0
  failures=$(( 10#$failures + 1 ))
  echo "continuation.sh: could not resume $task before reaching Orca ($reason); checkpoint is still paused" >&2
  if [ -n "$retry_at" ] && [ "$failures" -lt 3 ]; then
    set_fields "$file" prestart_failures "$failures" launch_pending_at '' || exit 1
    if [ -n "${ORCHESTRATOR_RESUME_QUOTA:-}" ] || [ "$retry_kind" = quota ]; then
      [ "$retry_kind" = quota ] || resets=$(value "$file" resets_at)
      rearm "$file" "$task" "$(value "$file" agent)" "$retry_at" "$resets" "$reason"
    fi
    exit 1
  fi
  if [ -n "$retry_at" ]; then
    reason="$reason; transient retry limit reached ($failures failures before Orca)"
    echo "continuation.sh: $reason" >&2
  fi
  set_fields "$file" prestart_failures "$failures" launch_pending_at '' wake "failed: $reason"
  exit 1
}

# Uses the caller's start array and assigns out and receipt (the Orca answer path).
start_from_checkpoint() {
  local file=$1 task=$2 scratch rc next="" epoch temporary=0
  scratch=$(mktemp -d) || before_start_failed "$file" "$task" 'could not create temporary launch files' "$(( now + 300 ))"
  # If this process is interrupted inside launch.sh, reconcile before starting again.
  if ! set_fields "$file" launch_pending_at "$(iso_of "$(date +%s)")"; then
    rmdir -- "$scratch"
    before_start_failed "$file" "$task" 'could not record the pending launch'
  fi
  out=$(ORCHESTRATOR_RESUME_QUOTA="$scratch/quota" bash "$here/launch.sh" "$folder" "${start[@]}" 2> "$scratch/stderr"); rc=$?
  out=${out//$'\r'/}
  if [ -s "$scratch/quota" ]; then IFS= read -r next < "$scratch/quota"; fi
  if [ "$rc" = 1 ] && grep -Eq '^lock\.sh: .*[/]\.launch\.lock held by pid |^mktemp:' "$scratch/stderr"; then
    temporary=1
  fi
  cat "$scratch/stderr" >&2
  rm -f -- "$scratch/quota" "$scratch/stderr"
  rmdir -- "$scratch"
  printf '%s\n' "$out"
  receipt=$(sed -n 's/^(whole answer: \(.*\))$/\1/p' <<< "$out")
  if [ -z "$receipt" ] && ! grep -Eq '^session: term=|^Retry from the same directory and host: .* --retry-launch ' <<< "$out"; then
    if [ "$rc" = 3 ]; then
      [ -n "$next" ] || next=$(sed -n 's/^resume-at: \([^ ]*\)$/\1/p; s/^reset-at: \([^ ]*\) (not queued)$/\1/p' <<< "$out" | head -1)
      [ -n "$next" ] && epoch=$(epoch_of "${next%$'\r'}" 2>/dev/null) || epoch=$(( $(date +%s) + 300 ))
      before_start_failed "$file" "$task" 'launch.sh refused on quota' "$epoch" quota
    fi
    if [ "$temporary" = 1 ]; then
      before_start_failed "$file" "$task" "launch.sh exited $rc without a start receipt" "$(( $(date +%s) + 300 ))"
    fi
    before_start_failed "$file" "$task" "launch.sh exited $rc without a start receipt"
  fi
  return "$rc"
}

new_session() {
  local file=$1 task=$2 out rc reply receipt dispatch previous_dispatch outcome terminal stamp
  local -a start=()
  if ! read_argv "$(value "$file" argv)"; then
    before_start_failed "$file" "$task" 'missing or invalid original worker-start arguments'
  fi
  append_checkpoint "$file" "$task" || before_start_failed "$file" "$task" 'could not prepare the resume spec'
  start_from_checkpoint "$file" "$task"; rc=$?
  if [ -r "$receipt" ] && reply=$(awk -f "$here/json-fields.awk" "$receipt"); then
    outcome=$(field "$reply" /result/state)
    dispatch=$(field "$reply" /result/dispatchId)
    if [ "$(field "$reply" /error/code)" = outcome_unknown ]; then
      outcome=outcome_unknown
      [ -n "$dispatch" ] || dispatch=$(field "$reply" /error/details/dispatchId)
    fi
  fi
  stamp=$(iso_of "$(date +%s)") || return 1
  if [ -z "$dispatch" ]; then
    set_fields "$file" status reconcile resuming_at "$stamp" launch_pending_at '' || return 1
    reconcile_launch "$file" "$task"
    return 1
  fi
  previous_dispatch=$(value "$file" dispatch)
  terminal=$(field "$reply" /result/terminal)
  set_fields "$file" status resuming resuming_at "$stamp" launch_pending_at '' previous_dispatch "$previous_dispatch" \
    dispatch "$dispatch" terminal "$terminal" || return 1
  if [ "$rc" != 0 ] || [ "$outcome" = outcome_unknown ] || [ "$(field "$reply" /ok literal)" != true ]; then
    echo "continuation.sh: Orca reported dispatch $dispatch for $task (exit $rc, state ${outcome:-unknown})" >&2
    reconcile_launch "$file" "$task"
    return 1
  fi
  set_fields "$file" status resumed resumed "new session $stamp" wake done || return 1
  if [[ "$previous_dispatch" =~ ^[A-Za-z0-9_.-]+$ ]] && [ "$previous_dispatch" != "$dispatch" ]; then
    rm -f -- "$folder/state/launches/$previous_dispatch.argv" || return 1
  fi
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
      valid_session_id "$id" && set_fields "$file" status paused session "$id" session_pane "$pane" pane '' || return 2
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
  local file=$1 task=$2 retry dispatch attempted
  attempted=$(value "$file" launch_pending_at); [ -n "$attempted" ] || attempted=$(value "$file" resuming_at)
  echo "continuation.sh: reconcile the launch for $task attempted at $attempted before retrying" >&2
  if [ -n "$(value "$file" previous_dispatch)" ]; then
    dispatch=$(value "$file" dispatch)
    [ -z "$dispatch" ] || echo "continuation.sh: recorded dispatch $dispatch" >&2
  fi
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
  local file=$1 task=$2 session=$3 out rc receipt id terminal pane operation retry stamp
  local -a start=()
  if ! read_argv "$(value "$file" argv)"; then
    before_start_failed "$file" "$task" 'missing or invalid independent launch arguments'
  fi
  start=(--independent --replace-dead "${start[@]}")
  append_checkpoint "$file" "$task" || before_start_failed "$file" "$task" 'could not prepare the resume spec'
  start_from_checkpoint "$file" "$task"; rc=$?
  id=$(printf '%s\n' "$out" | sed -n 's/^session-id: \([^ ]*\).*$/\1/p')
  read -r terminal pane operation < <(printf '%s\n' "$out" | sed -n 's/^session: term=\([^ ]*\) pane=\([^ ]*\) op=\([^ ]*\)$/\1 \2 \3/p')
  retry=$(sed -n '/^Retry from the same directory and host: .* --retry-launch /p' <<< "$out")
  stamp=$(iso_of "$(date +%s)") || return 1
  if [ "$rc" != 0 ] || [ -z "$terminal" ] || [ -z "$pane" ] || [ -z "$operation" ]; then
    set_fields "$file" status reconcile resuming_at "$stamp" launch_pending_at '' launch_retry "$retry" || return 1
    echo "continuation.sh: launch for $task gave no confirmed independent session (exit $rc): reconcile before retrying" >&2
    return 1
  fi
  if [ "$id" = pending ]; then
    set_fields "$file" status awaiting_session launch_pending_at '' previous_session "$session" session '' \
      terminal "$terminal" pane "$pane" operation "$operation" || return 1
    defer_session_lookup "$file" "$task"
  fi
  if ! valid_session_id "$id"; then
    set_fields "$file" status reconcile resuming_at "$stamp" launch_pending_at '' || return 1
    echo "continuation.sh: launch for $task gave an invalid independent session ID: reconcile before retrying" >&2
    return 1
  fi
  set_fields "$file" status resumed launch_pending_at '' previous_session "$session" session "$id" terminal "$terminal" \
    session_pane "$pane" resumed "new session $stamp" wake done
}

session_terminal() {
  local session=$1 selector=$2 pane
  pane=$(bash "$here/session.sh" pane-for-id "$session" "$selector") || return 1
  terminal_status '' "$pane" "$selector" handle
}

mail_checkpoint() {
  local task=$1 session=$2 selector=$3 body=$4 handle=${5:-} sent rc to
  local -a mail=(--type status --subject "[$task] continue" --body-file "$body")
  to=${handle:-orca_session_id:${session#orca_session_id:}}
  sent=$(orca_read --keep-error orchestration send --to "$to" "${mail[@]}")
  rc=$?
  if [ -z "$handle" ] && [ "$rc" != 0 ] && [ "$(field "$sent" /error/code)" = session_caller_terminal_agent ]; then
    handle=$(session_terminal "$session" "$selector") || return 1
    sent=$(orca_read orchestration send --to "$handle" "${mail[@]}")
    rc=$?
  fi
  [ "$rc" = 0 ] && [ "$(field "$sent" /ok literal)" = true ] &&
    [ "$(field "$sent" /result/delivery)" != follow_up ] &&
    [ "$(field "$sent" /delivery)" != follow_up ]
}

# Return the terminal handle when an unlisted session still has a live terminal.
# Exit 1 means confirmed gone. Exit 0 with no handle means mail the listed session ID.
independent_destination() {
  local file=$1 session=$2 selector=$3 terminal pane
  bash "$here/session.sh" alive "$session" "$selector"
  case $? in
    0) return 0 ;;
    1) ;;
    *) return 2 ;;
  esac
  terminal=$(value "$file" terminal)
  pane=$(value "$file" session_pane); [ -n "$pane" ] || pane=$(value "$file" pane)
  if [ -n "$terminal$pane" ]; then
    terminal_status "$terminal" "$pane" "$selector" handle
  else
    bash "$here/session.sh" alive "$session" "$selector"
  fi
}

wake_independent() {
  local file=$1 task=$2 session=$3 session_listed=$4 selector body native handle=""
  selector=$(independent_worktree "$file") || before_start_failed "$file" "$task" 'missing or invalid independent launch arguments'
  if [ "$session_listed" != 1 ]; then
    handle=$(independent_destination "$file" "$session" "$selector")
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
  body=$(mktemp "$store/$task.continue.XXXXXX") ||
    before_start_failed "$file" "$task" 'could not create a temporary continuation message' "$(( now + 300 ))"
  if ! native=$(absolute_path "$body") || ! resume_spec "$file" "$task" > "$body" ||
     ! set_fields "$file" status resuming resuming_at "$(iso_of "$(date +%s)")"; then
    rm -f "$body"
    return 1
  fi
  if ! mail_checkpoint "$task" "$session" "$selector" "$native" "$handle"; then
    rm -f "$body"
    echo "continuation.sh: mail to independent session $session for $task was not confirmed: reconcile before retrying" >&2
    return 1
  fi
  rm -f "$body"
  set_fields "$file" status resumed resumed "same session $(iso_of "$(date +%s)")" wake done || return 1
  echo "wake: $task resumed by mail in independent session $session${handle:+ via $handle}"
}

send_continue() {
  local file=$1 task=$2 terminal=$3 body native sent
  body=$(mktemp "$store/$task.continue.XXXXXX") ||
    before_start_failed "$file" "$task" 'could not create a temporary continuation message' "$(( now + 300 ))"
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
  local selected_checkpoint
  valid_task "$task"
  # An in-flight wake owns the task lock even while waiting for Orca to start.
  # Check it before waiting on the dispatch lock, then take both in the usual order.
  if [ -d "$store/$task.lock" ]; then
    take_wake_lock "$task"
    release_task_lock || exit 1
  fi
  take_dispatch_lock || exit 1
  take_wake_lock "$task"
  file=$(checkpoint_of "$task")
  if [ ! -f "$file" ]; then echo "wake: no checkpoint for $task: it is complete or already cleared"; exit 0; fi
  dispatch=$(value "$file" dispatch)
  if [ -n "$dispatch" ]; then
    select_checkpoint "$dispatch" "$(value "$file" previous_dispatch)" || exit 1
  fi
  # The task lock protects status and launch_pending_at through the Orca calls.
  release_dispatch_lock || exit 1
  agent=$(value "$file" agent)
  status=$(value "$file" status)
  case "$status" in
    superseded)
      echo "wake: $task was superseded: only the wake is cleaned up"
      drop_wake "$task" "$agent"; exit $? ;;
    resumed)
      echo "wake: $task was already resumed ($(value "$file" resumed)): only the wake is cleaned up"
      set_fields "$file" wake done || exit 1
      drop_wake "$task" "$agent"; exit $? ;;
    resuming|reconcile)
      reconcile_launch "$file" "$task"; exit 1 ;;
  esac
  if [ -n "$(value "$file" launch_pending_at)" ]; then
    reconcile_launch "$file" "$task"; exit 1
  fi
  session=$(value "$file" session)
  if [ "$status" = awaiting_session ] || { [ -z "$session" ] && [ -n "$(value "$file" pane)" ]; }; then
    resolve_pending_session "$file"
    case $? in
      0) session_listed=1 ;;
      1)
        set_fields "$file" status paused session "$(value "$file" previous_session)" pane '' operation '' || exit 1 ;;
      *) defer_session_lookup "$file" "$task" ;;
    esac
  fi
  reading=$(wake_time "$agent" "$(value "$file" model)") ||
    before_start_failed "$file" "$task" 'could not create a temporary quota file' "$(( now + 300 ))"
  case "$reading" in
    [0-9]*) rearm "$file" "$task" "$agent" "$reading" ;;
    backoff$'\t'*)
      epoch=$(backoff_time "$agent") || exit 1
      rearm "$file" "$task" "$agent" "$epoch" "unknown: ${reading#*$'\t'}" ;;
    unknown$'\t'*)
      epoch=$(( $(date +%s) + 3600 ))
      rearm "$file" "$task" "$agent" "$epoch" "unknown: ${reading#*$'\t'}" "quota is unreadable (${reading#*$'\t'})" ;;
  esac
  session=$(value "$file" session)
  if [ -n "$session" ]; then
    if ! valid_session_id "$session"; then
      echo "continuation.sh: reconcile the independent session ID for $task in Orca before retrying" >&2; exit 1
    fi
    wake_independent "$file" "$task" "$session" "$session_listed" || exit 1
    drop_wake "$task" "$agent"; exit $?
  fi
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
  take_dispatch_lock || exit 1
  take_lock "$task" 60 || exit 1
  file=$(checkpoint_of "$task")
  [ -f "$file" ] || { echo "done: no checkpoint for $task"; exit 0; }
  drop_wake "$task" "$(value "$file" agent)" || exit 1
  rm -f "$file" "$store/$task.resume-spec.md" || exit 1
  echo "done: the checkpoint and the pending wake of $task are cleared"
}

show() {
  [ $# = 0 ] || usage
  local file status
  for file in "$store"/*.tsv; do
    [ -f "$file" ] || continue
    status=$(value "$file" status)
    [ "$status" != superseded ] || continue
    printf -- '- %s, %s (%s, %s hit(s)): resets %s; wake %s; next: %s\n' "$(value "$file" task)" \
      "$status" "$(value "$file" agent)" "$(value "$file" hits)" \
      "$(value "$file" resets_at)" "$(value "$file" wake)" "$(value "$file" next)"
  done
}

# Read the task ID or title from the decoded launch arguments, ignoring option values and --.
launch_task() {
  local i title="" id=""
  for ((i=0; i<${#start[@]}; i++)); do
    case "${start[i]}" in
      --) break ;;
      --task) id=${start[i+1]:-}; i=$((i + 1)) ;;
      --task=*) id=${start[i]#*=} ;;
      --task-title) title=${start[i+1]:-}; i=$((i + 1)) ;;
      --task-title=*) title=${start[i]#*=} ;;
      --spec-file|--prompt|--spec|--on|--worktree|--agent|--terminal|--model|--effort|--deps|--parent|\
      --name|--repo|--base-branch|--display-name|--comment|--setup|--retry-of|--timeout-ms|--run|\
      --from|--retry-request|--item|--for|--environment|--pairing-code|--provider) i=$((i + 1)) ;;
    esac
  done
  printf '%s' "${id:-${title:-$1}}" | tr -c 'A-Za-z0-9_.-' '_'
}

# scan: see the header. A worker that is running a turn is never matched. Orca has no field that
# says so plainly (orca-verify.md item 5), so "busy" is: activity is working, or a stage that is
# neither settled nor input_accepted; a missing stage and activity leave the decision to the text.
scan() {
  [ $# = 0 ] || usage
  local launches="$folder/state/launches" rec id agent model name term shown liveness activity stage state
  local text patterns task rc=0 listed answer selected_checkpoint t
  local -a start
  for rec in "$launches"/*.argv; do
    [ -f "$rec" ] || continue
    id=$(value "$rec" dispatch); [ -n "$id" ] || id=$(basename "$rec" .argv)
    if [ -d "$store" ]; then
      take_dispatch_lock && select_checkpoint "$id" && release_dispatch_lock || exit 1
      [ -z "$selected_checkpoint" ] || continue
    fi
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
    start=()
    if ! read_argv "$(value "$rec" argv)"; then
      echo "scan: the recorded argv of $id is invalid: skipped" >&2; rc=1; continue
    fi
    task=$(launch_task "${name:-$id}")
    echo "scan: $id stopped on its usage limit: hit $task"
    set -- --task "$task" --dispatch "$id" --terminal "$term" --agent "$agent"
    [ -z "$model" ] || set -- "$@" --model "$model"
    if ! ( bash "$here/continuation.sh" hit "$folder" --scan "$@" --step "unknown (found by scan)" \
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
