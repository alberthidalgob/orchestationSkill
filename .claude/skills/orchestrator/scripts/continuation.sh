#!/usr/bin/env bash
# continuation.sh: carry on a task that a usage limit stopped mid-work (references/context.md,
# "When the usage limit stops everything" and "Resuming on its own").
#
#   continuation.sh hit  <folder> --task T --dispatch D --terminal H --agent A [--model M]
#                        [--worktree W] --step S --done X --next N
#   continuation.sh wake <folder> <task>
#   continuation.sh done <folder> <task>
#   continuation.sh show <folder>
#
# <folder> is the orchestrator that owns the task (the super for a sub, a sub for its worker).
# The checkpoint is <folder>/state/continuation/<task>.tsv, one "key TAB value" per line, written
# atomically (a temporary file in the same folder, then a rename). Tabs and line breaks in a
# value become spaces.
#
# hit   saves the session (dispatch, terminal, agent, model, worktree) and the checkpoint (step,
#       done, next), reads the provider's limit with quota.sh and schedules one wake at the latest
#       reset of the limits at 95 % or more, plus 5 minutes. The wake is the line
#       `continuation.sh wake <folder> <task>` in the super's resume queue for that provider
#       (resume.sh, which keeps one queue and one Orca automation per provider and never queues a
#       line twice). A second hit of the same task replaces the checkpoint and keeps that one line.
#       No reset known: no wake is scheduled; "wake: unknown: <why>" is recorded, and the task is
#       woken by the next orchestrator start (reload.sh lists it) or by the user. Orca refused the
#       automation: "wake: failed: <why>" is recorded and the exit is 1; the line stays queued,
#       so the next resume.sh call for that provider schedules it.
# wake  resumes the task once: the original session when its dispatch is live and its terminal
#       is listed (it is sent "Sigue"), otherwise a new session started by launch.sh from the
#       checkpoint. A wake that finds no checkpoint, a task already resumed, or a task Orca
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
command=$1; folder=$(printf '%s' "$2" | tr '\\' '/'); shift 2
[ -f "$folder/.orchestrator.json" ] || { echo "continuation.sh: not an orchestrator folder: $folder" >&2; exit 1; }
folder=$(cd "$folder" && pwd)
store="$folder/state/continuation"

flat() { tr -d '\r\n' < "$1"; }
super_workspace() {
  local d=$folder p
  while [ -n "$d" ] && [ "$d" != "/" ] && [ "$d" != "." ]; do
    if [ -f "$d/.orchestrator.json" ] && flat "$d/.orchestrator.json" | grep -q '"level" *: *"super"'; then echo "$d"; return 0; fi
    p=$(dirname "$d"); [ "$p" = "$d" ] && break; d=$p
  done
  echo "continuation.sh: no super .orchestrator.json above $folder" >&2; return 1
}

valid_task() { [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "continuation.sh: not a task id: $1" >&2; exit 2; }; }
checkpoint_of() { printf '%s/%s.tsv' "$store" "$1"; }
value() { awk -F '\t' -v key="$2" '$1 == key { print substr($0, length(key) + 2); exit }' "$1"; }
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
release() { [ -z "$lock_dir" ] || rmdir "$lock_dir" 2>/dev/null; lock_dir=""; }
trap release EXIT
trap 'exit 1' HUP INT TERM
# take_lock <task> <tries>: the task's lock; with 1 try a held lock is someone else's wake
take_lock() {
  local lock="$store/$1.lock" i
  mkdir -p "$store" || return 1
  for ((i=0; i<$2; i++)); do
    if mkdir "$lock" 2>/dev/null; then lock_dir=$lock; return 0; fi
    [ "$2" -gt 1 ] && sleep 1
  done
  return 1
}

iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
now=$(date +%s)

# wake_time <provider> <model>: "<epoch>" of the wake, or "unknown<TAB><why>"
wake_time() {
  local limits error latest="" exhausted=0 used reset what
  local -a args=("$1"); [ -n "$2" ] && args+=(--model "$2")
  error=$(mktemp) || return 1
  if ! limits=$(bash "$here/quota.sh" "${args[@]}" 2>"$error"); then
    printf 'unknown\t%s\n' "$(sed 's/^quota.sh: //' "$error" | head -1)"; rm -f "$error"; return 0
  fi
  rm -f "$error"
  while IFS=$'\t' read -r used reset kind what; do
    [ -n "$used" ] && [ "$used" -ge 95 ] || continue
    exhausted=1
    [ "$reset" = - ] && continue
    [ -z "$latest" ] || [ "$reset" -gt "$latest" ] && latest=$reset
  done <<< "$limits"
  if [ "$exhausted" = 0 ]; then printf 'unknown\tno %s limit at 95 %% or more in its source (the reading may be older than the stop)\n' "$1"
  elif [ -z "$latest" ]; then printf 'unknown\tthe %s limit is exhausted but its source gives no reset time\n' "$1"
  else echo $(( latest + 300 )); fi
}

# schedule <task> <provider> <epoch>: queue the task's one wake with resume.sh; prints the record
schedule() {
  local ws out rc
  ws=$(super_workspace) || { echo "failed: no super workspace above $folder"; return 1; }
  out=$(bash "$here/resume.sh" "$ws" --provider "$2" "$(iso_of "$3")" bash "$here/continuation.sh" wake "$folder" "$1" 2>&1); rc=$?
  if [ "$rc" = 0 ]; then
    echo "scheduled $(printf '%s\n' "$out" | sed -n 's/^resume-at: //p' | head -1) ($(printf '%s\n' "$out" | sed -n 's/^resume-automation: //p' | head -1))"
  else
    echo "failed: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300)"
  fi
  return "$rc"
}

# drop_wake <task> <provider>: remove the task's queued wake, unless resume.sh is running it
drop_wake() {
  local ws
  [ -z "${ORCHESTRATOR_RESUME_QUOTA:-}" ] || return 0
  ws=$(super_workspace) || return 1
  bash "$here/resume.sh" "$ws" --provider "$2" --drop bash "$here/continuation.sh" wake "$folder" "$1"
}

hit() {
  local task="" dispatch="" terminal="" agent="" model="" worktree="" step="" done_="" next=""
  while [ $# -ge 2 ]; do
    case "$1" in
      --task) task=$2 ;; --dispatch) dispatch=$2 ;; --terminal) terminal=$2 ;; --agent) agent=$2 ;;
      --model) model=$2 ;; --worktree) worktree=$2 ;; --step) step=$2 ;; --done) done_=$2 ;; --next) next=$2 ;;
      *) usage ;;
    esac
    shift 2
  done
  [ $# = 0 ] && [ -n "$task" ] && [ -n "$dispatch" ] && [ -n "$agent" ] && [ -n "$next" ] || usage
  valid_task "$task"
  take_lock "$task" 60 || { echo "continuation.sh: timed out acquiring $store/$task.lock" >&2; exit 1; }
  local file hits=1 reading resets wake rc=0
  file=$(checkpoint_of "$task")
  [ -f "$file" ] && hits=$(( $(value "$file" hits) + 1 ))
  reading=$(wake_time "$agent" "$model") || exit 1
  write_checkpoint "$file" task "$task" status paused dispatch "$dispatch" terminal "$terminal" \
    agent "$agent" model "$model" folder "$folder" worktree "$worktree" \
    step "$step" done "$done_" next "$next" hit_at "$(iso_of "$now")" hits "$hits" || exit 1
  if [[ "$reading" == unknown* ]]; then
    resets="unknown: ${reading#unknown$'\t'}"
    wake="unknown: no wake scheduled; woken by the next orchestrator start (reload.sh lists it) or by the user"
  else
    resets=$(iso_of "$(( reading - 300 ))")
    wake=$(schedule "$task" "$agent" "$reading") || rc=1
  fi
  set_fields "$file" resets_at "$resets" wake "$wake" || exit 1
  echo "checkpoint: $file"; echo "resets-at: $resets"; echo "wake: $wake"
  [ "$rc" = 0 ] || echo "continuation.sh: the wake was not scheduled; it stays queued for the next resume.sh call on $agent" >&2
  exit "$rc"
}

# orca_read <args...>: the answer as json-fields lines
orca_read() {
  local answer
  answer=$(bash "$here/orca.sh" "$folder" --full "$@") || return 1
  printf '%s\n' "$answer" | awk -f "$here/json-fields.awk"
}
field() { printf '%s\n' "$1" | awk -F '\t' -v path="$2" '$1 == path { print $3; exit }'; }

# task_completed <worker-show fields>: Orca reports the dispatch's task completed or cancelled
task_completed() {
  local run task listing status
  run=$(field "$1" /result/runId); task=$(field "$1" /result/taskId)
  [ -n "$run" ] && [ -n "$task" ] || return 1
  listing=$(orca_read orchestration task-list --run "$run") || return 1
  status=$(printf '%s\n' "$listing" | awk -F '\t' -v task="$task" '
    $1 ~ /^\/result\/tasks\/[0-9]+\/(id|status)$/ { split($1, p, "/"); rows[p[4],p[5]] = $3; seen[p[4]] = 1 }
    END { for (i in seen) if (rows[i,"id"] == task) print rows[i,"status"] }')
  case "$status" in completed|cancelled|canceled) return 0 ;; *) return 1 ;; esac
}

terminal_listed() {
  local terminals
  [ -n "$1" ] || return 1
  terminals=$(orca_read terminal list) || return 1
  printf '%s\n' "$terminals" | awk -F '\t' -v handle="$1" '
    $1 ~ /^\/result\/terminals\/[0-9]+\/handle$/ && $3 == handle { found = 1 } END { exit !found }'
}

# rearm <file> <task> <provider> <epoch>: one new wake for a limit that is still exhausted
rearm() {
  local iso wake; iso=$(iso_of "$4")
  if [ -n "${ORCHESTRATOR_RESUME_QUOTA:-}" ]; then
    printf '%s\n' "$iso" > "$ORCHESTRATOR_RESUME_QUOTA" || exit 1
    set_fields "$1" resets_at "$(iso_of "$(( $4 - 300 ))")" wake "scheduled $iso (rearmed by resume.sh)" || exit 1
    echo "rearmed: the $3 limit is still exhausted; resume.sh reschedules this wake for $iso"; exit 3
  fi
  wake=$(schedule "$2" "$3" "$4"); local rc=$?
  set_fields "$1" resets_at "$(iso_of "$(( $4 - 300 ))")" wake "$wake" || exit 1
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

# new_session <file> <task>: start the task again through launch.sh; 0 started, 3 refused
new_session() {
  local file=$1 task=$2 spec refusal out rc agent model worktree
  agent=$(value "$file" agent); model=$(value "$file" model); worktree=$(value "$file" worktree)
  spec="$store/$task.resume-spec.md"; refusal=$(mktemp) || return 1
  resume_spec "$file" "$task" > "$spec" || return 1
  local -a start=(--spec-file "$spec" --agent "$agent" --task-title "Resume $task")
  [ -n "$model" ] && start+=(--model "$model")
  [ -n "$worktree" ] && start+=(--worktree "$worktree")
  out=$(ORCHESTRATOR_RESUME_QUOTA="$refusal" bash "$here/launch.sh" "$folder" "${start[@]}"); rc=$?
  printf '%s\n' "$out"
  if [ "$rc" = 3 ] && [ -s "$refusal" ]; then
    local next; IFS= read -r next < "$refusal"; rm -f "$refusal"
    rearm "$file" "$task" "$agent" "$(date -d "$next" +%s)"
  fi
  rm -f "$refusal"
  [ "$rc" = 0 ] || { echo "continuation.sh: the new session for $task did not start (exit $rc); the checkpoint is kept" >&2; return 1; }
  set_fields "$file" status resumed previous_dispatch "$(value "$file" dispatch)" \
    dispatch "$(printf '%s' "$out" | grep -o 'ctx_[A-Za-z0-9]*' | head -1)" \
    terminal "$(printf '%s' "$out" | grep -o 'term_[A-Za-z0-9-]*' | head -1)" \
    resumed "new session $(iso_of "$(date +%s)")" wake "done"
}

wake() {
  [ $# = 1 ] || usage
  local task=$1 file agent reading shown liveness terminal
  valid_task "$task"
  if ! take_lock "$task" 1; then echo "wake: another wake holds $store/$task.lock: nothing to do here (if none is running, remove that folder)"; exit 0; fi
  file=$(checkpoint_of "$task")
  if [ ! -f "$file" ]; then echo "wake: no checkpoint for $task: it is complete or already cleared"; exit 0; fi
  agent=$(value "$file" agent)
  if [ "$(value "$file" status)" = resumed ]; then
    echo "wake: $task was already resumed ($(value "$file" resumed)): only the wake is cleaned up"
    set_fields "$file" wake done || exit 1
    drop_wake "$task" "$agent"; exit 0
  fi
  shown=$(orca_read orchestration worker-show --dispatch "$(value "$file" dispatch)") || shown=""
  if [ -n "$shown" ] && task_completed "$shown"; then
    echo "wake: Orca reports the task of $task completed: the checkpoint and the wake are cleared"
    rm -f "$file" "$store/$task.resume-spec.md"; drop_wake "$task" "$agent"; exit 0
  fi
  reading=$(wake_time "$agent" "$(value "$file" model)") || exit 1
  [[ "$reading" == unknown* ]] || rearm "$file" "$task" "$agent" "$reading"
  liveness=$(field "$shown" /result/liveness)
  terminal=$(value "$file" terminal)
  # a session with no terminal is a chat: its dispatch is its identity
  if [ "$liveness" = live ] && { [ -z "$terminal" ] || terminal_listed "$terminal"; }; then
    bash "$here/orca.sh" "$folder" orchestration send --to "dispatch:$(value "$file" dispatch)" \
      --subject Sigue --body Sigue --type status || { echo "continuation.sh: Sigue was not delivered to $task" >&2; exit 1; }
    set_fields "$file" status resumed resumed "same session $(iso_of "$(date +%s)")" wake done || exit 1
    echo "wake: $task resumed in its own session"
  elif [ "$liveness" = live ]; then
    echo "continuation.sh: the dispatch of $task is live but its terminal is not listed: reconcile it before a new session starts (never two sessions for one task)" >&2; exit 1
  else
    new_session "$file" "$task" || exit 1
    echo "wake: $task resumed in a new session from the checkpoint"
  fi
  drop_wake "$task" "$agent"; exit 0
}

finish() {
  [ $# = 1 ] || usage
  local task=$1 file
  valid_task "$task"
  take_lock "$task" 60 || { echo "continuation.sh: timed out acquiring $store/$task.lock" >&2; exit 1; }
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
