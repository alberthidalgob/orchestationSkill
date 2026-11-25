#!/usr/bin/env bash
# continuation.sh: carry on a task that a usage limit stopped mid-work (references/context.md,
# "When the usage limit stops everything" and "Resuming on its own").
#
#   continuation.sh hit  <folder> --task T --dispatch D --terminal H --agent A [--model M]
#                        [--worktree W] --step S --done X --next N -- <worker-start arguments...>
#   continuation.sh wake <folder> <task>
#   continuation.sh done <folder> <task>
#   continuation.sh show <folder>
#
# <folder> is the orchestrator that owns the task (the super for a sub, a sub for its worker).
# The checkpoint is <folder>/state/continuation/<task>.tsv, one "key TAB value" per line, written
# atomically (a temporary file in the same folder, then a rename). Tabs and line breaks in a
# value become spaces.
#
# hit   saves the session, checkpoint and original worker-start arguments, reads the provider's
#       limit with quota.sh and schedules one wake at the latest reset of the limits at 95 % or
#       more, plus 5 minutes, or with backoff when an exhausted limit gives no reset. The wake is
#       `continuation.sh wake <folder> <task>` in the owner's resume queue for that provider
#       (resume.sh, which keeps one queue and one Orca automation per provider and never queues a
#       line twice). A second hit of the same task replaces the checkpoint and keeps that one line.
#       No exhausted window found: no wake is scheduled; "wake: unknown: <why>" is recorded, and the task is
#       woken by the next orchestrator start (reload.sh lists it) or by the user. Orca refused the
#       automation: "wake: failed: <why>" is recorded and the exit is 1; the line stays queued,
#       so the next resume.sh call for that provider schedules it.
# wake  sends the next step to the original session when its dispatch is live and its terminal
#       is listed. A successful read of a dispatch that is no longer live allows one new session
#       through launch.sh. A wake that finds no checkpoint, a task already resumed, or a task Orca
#       reports completed only cleans up. A wake that finds the limit still at 95 % or more
#       rearms: under resume.sh --run it hands the new time back (exit 3), otherwise it queues it.
#       Two wakes at once: the second finds the task's lock held and does nothing.
# done  clears the task's checkpoint and its pending wake. Run it when the task is complete.
# show  prints the open checkpoints of <folder>, for reload.sh.
#
# Exit 0 done or nothing to do, 1 failed (the reason on stderr), 2 usage, 3 rearmed under
# resume.sh --run (the new time is in $ORCHESTRATOR_RESUME_QUOTA).

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: continuation.sh hit|wake|done|show <folder> ... (see the header)" >&2; exit 2; }
[ $# -ge 2 ] || usage
command=$1; folder=${2//$'\r'/}; folder=${folder//\\//}; shift 2
[ -f "$folder/.orchestrator.json" ] || { echo "continuation.sh: not an orchestrator folder: $folder" >&2; exit 1; }
folder=$(CDPATH= cd -- "$folder" && pwd) || exit 1
store="$folder/state/continuation"

valid_task() { [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "continuation.sh: not a task id: $1" >&2; exit 2; }; }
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
      --spec|--task-title|--task|--retry-of|--retry-request|--agent|--model|--effort|--terminal)
        i=$((i + 1)) ;;
    esac
  done
  printf -v saved '%q ' "${start[@]}"
  printf '%s\n' "${saved% }"
}

hit() {
  local task="" dispatch="" terminal="" agent="" model="" worktree="" step="" done_="" next=""
  while [ $# -ge 2 ]; do
    case "$1" in
      --task) task=$2 ;; --dispatch) dispatch=$2 ;; --terminal) terminal=$2 ;; --agent) agent=$2 ;;
      --model) model=$2 ;; --worktree) worktree=$2 ;; --step) step=$2 ;; --done) done_=$2 ;; --next) next=$2 ;;
      --) break ;;
      *) usage ;;
    esac
    shift 2
  done
  [ $# -ge 2 ] && [ "$1" = -- ] && [ -n "$task" ] && [ -n "$dispatch" ] && [ -n "$agent" ] && [ -n "$next" ] || usage
  shift
  valid_task "$task"
  local file argv hits=1 reading resets wake rc=0 epoch
  argv=$(save_argv "$@") || exit 1
  take_lock "$task" 60 || exit 1
  file=$(checkpoint_of "$task")
  [ -f "$file" ] && hits=$(( $(value "$file" hits) + 1 ))
  reading=$(wake_time "$agent" "$model") || exit 1
  write_checkpoint "$file" task "$task" status paused dispatch "$dispatch" terminal "$terminal" \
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
  [ "$rc" = 0 ] || echo "continuation.sh: the wake was not scheduled; it stays queued for the next resume.sh call on $agent" >&2
  exit "$rc"
}

# orca_read <args...>: the answer as json-fields lines
orca_read() {
  local answer
  local -a deadline=()
  if command -v timeout >/dev/null 2>&1; then deadline=(timeout 30)
  elif command -v gtimeout >/dev/null 2>&1; then deadline=(gtimeout 30); fi
  answer=$("${deadline[@]}" bash "$here/orca.sh" "$folder" --full "$@") || return 1
  printf '%s\n' "$answer" | awk -f "$here/json-fields.awk"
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

# rearm <file> <task> <provider> <epoch>: one new wake for a limit that is still exhausted
rearm() {
  local iso wake resets=${5:-}; iso=$(iso_of "$4") || exit 1
  [ -n "$resets" ] || resets=$(iso_of "$(( $4 - 300 ))") || exit 1
  if [ -n "${ORCHESTRATOR_RESUME_QUOTA:-}" ]; then
    printf '%s\n' "$iso" > "$ORCHESTRATOR_RESUME_QUOTA" || exit 1
    set_fields "$1" resets_at "$resets" wake "scheduled $iso (rearmed by resume.sh)" || exit 1
    echo "rearmed: the $3 limit is still exhausted; resume.sh reschedules this wake for $iso"; exit 3
  fi
  wake=$(schedule "$2" "$3" "$4"); local rc=$?
  set_fields "$1" resets_at "$resets" wake "$wake" || exit 1
  echo "rearmed: the $3 limit is still exhausted; wake: $wake"; exit "$rc"
}

resume_spec() {
  local file=$1 task=$2
  printf 'Resume task %s from your files and the checkpoint.\n\n' "$task"
  printf 'Your previous session (dispatch %s, terminal %s) stopped on the %s usage limit at %s and is gone.\n' \
    "$(value "$file" dispatch)" "$(value "$file" terminal)" "$(value "$file" agent)" "$(value "$file" hit_at)"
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
      --spec)
        inline=${start[i+1]:-}; start[i]=--spec-file; start[i+1]=$native; break ;;
      --spec=*) inline=${arg#*=}; start[i]="--spec-file=$native"; break ;;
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

new_session() {
  local file=$1 task=$2 refusal out rc reply receipt dispatch next epoch
  local -a start=()
  if ! read_argv "$(value "$file" argv)"; then
    echo "continuation.sh: missing or invalid original worker-start arguments for $task: reconcile the checkpoint" >&2
    return 1
  fi
  append_checkpoint "$file" "$task" || return 1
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
  set_fields "$file" status resumed previous_dispatch "$(value "$file" dispatch)" dispatch "$dispatch" \
    terminal "$(field "$reply" /result/terminal)" resumed "new session $(iso_of "$(date +%s)")" wake done || return 1
  printf '%s\n' "$out"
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
  local task=$1 file agent reading dispatch shown liveness terminal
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
  case "$(value "$file" status)" in
    resumed)
      echo "wake: $task was already resumed ($(value "$file" resumed)): only the wake is cleaned up"
      set_fields "$file" wake done || exit 1
      drop_wake "$task" "$agent"; exit $? ;;
    resuming)
      echo "continuation.sh: reconcile the launch for $task attempted at $(value "$file" resuming_at) before retrying" >&2; exit 1 ;;
  esac
  reading=$(wake_time "$agent" "$(value "$file" model)") || exit 1
  case "$reading" in [0-9]*) rearm "$file" "$task" "$agent" "$reading" ;; esac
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

case "$command" in
  hit) hit "$@" ;;
  wake) wake "$@" ;;
  done) finish "$@" ;;
  show) show "$@" ;;
  *) usage ;;
esac
