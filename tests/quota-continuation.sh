#!/usr/bin/env bash
# Run with bash tests/quota-continuation.sh. Scratch state, a stubbed Orca and agy, fake limits
# and rollouts; no network. Covers continuation.sh, quota.sh and resume.sh --drop.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home" STUB="$scratch/stub"
export ORCA_LOG="$scratch/orca"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin" "$TMPDIR" "$HOME/.claude" "$STUB"
unset ORCHESTRATOR_RESUME_QUOTA

printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$scratch/bin/sleep"
cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
# Stub Orca: answers from files in $STUB, logs every call to $ORCA_LOG.
echo "$*" >> "$ORCA_LOG"
arg() { local want=$1; shift; while [ $# -gt 1 ]; do [ "$1" = "$want" ] && { echo "$2"; return; }; shift; done; }
case "$1 $2" in
  "orchestration worker-show")
    f="$STUB/dispatch-$(arg --dispatch "$@").json"; [ -f "$f" ] || { echo '{"ok":false,"error":{"code":"not_found"}}'; exit 1; }
    cat "$f" ;;
  "orchestration task-list")
    f="$STUB/tasks-$(arg --run "$@").json"; if [ -f "$f" ]; then cat "$f"; else echo '{"ok":true,"result":{"runId":"x","tasks":[]}}'; fi ;;
  "terminal list")
    if [ -f "$STUB/terminals.json" ]; then cat "$STUB/terminals.json"; else echo '{"ok":true,"result":{"terminals":[]}}'; fi ;;
  "terminal read") echo '{"ok":true,"result":{"text":"Usage limit reached"}}' ;;
  "orchestration send") echo '{"ok":true,"result":{"messageId":"msg_1","delivery":"relayed"}}' ;;
  "orchestration worker-start")
    [ "${START_EXIT:-0}" = 0 ] || exit "$START_EXIT"
    if [ "${START_UNKNOWN:-0}" = 1 ]; then
      echo '{"ok":true,"result":{"dispatchId":"ctx_new","state":"outcome_unknown","terminal":"term_new"}}'
      exit 0
    fi
    echo '{"ok":true,"result":{"dispatchId":"ctx_new","taskId":"task_new","terminal":"term_new"}}' ;;
  "automations create")
    [ -z "${CREATE_FAIL:-}" ] || { echo '{"ok":false,"error":{"message":"refused by the stub"}}'; exit 1; }
    n=$(( $(cat "$STUB/automation-count" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STUB/automation-count"
    id=$(printf 'bbbbbbbb-bbbb-bbbb-bbbb-%012d' "$n")
    name=$(arg --name "$@")
    printf '%s\t%s\n' "$id" "$name" >> "$STUB/automations"
    printf '{"ok":true,"id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","result":{"automation":{"id":"%s","name":"%s"}}}\n' "$id" "$name" ;;
  "automations remove")
    id=$3; [ -f "$STUB/automations" ] && { grep -v "^$id"$'\t' "$STUB/automations" > "$STUB/automations.new" || true; mv "$STUB/automations.new" "$STUB/automations"; }
    printf '{"ok":true,"result":{"removed":true,"id":"%s"}}\n' "$id" ;;
  "automations list")
    printf '%s' '{"ok":true,"result":{"automations":['
    if [ -f "$STUB/automations" ]; then
      awk -F '\t' '{printf "%s{\"id\":\"%s\",\"name\":\"%s\"}", (NR == 1 ? "" : ","), $1, $2}' "$STUB/automations"
    fi
    printf '%s\n' '],"items":[],"orphanCount":0}}' ;;
  *) exit 99 ;;
esac
EOF
cat > "$scratch/bin/agy" <<'EOF'
#!/usr/bin/env bash
cat "$STUB/agy-usage" 2>/dev/null
EOF
chmod +x "$scratch/bin/sleep" "$scratch/bin/orca" "$scratch/bin/agy"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect_exit() {
  local expected=$1 actual=0
  shift
  "$@" || actual=$?
  [ "$actual" = "$expected" ] || fail "expected exit $expected, got $actual: $*"
}
calls() { grep -c -- "$1" "$ORCA_LOG" || true; }
live_automations() { cat "$STUB/automations" 2>/dev/null | grep -c . || true; }

# workspace <name>: a super folder with a bot, a clean stub and no limits
workspace() {
  ws="$scratch/$1"
  mkdir -p "$ws/state"
  printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"
  printf '%s\n' 'Original task specification.' > "$ws/task.md"
  rm -rf "$STUB"; mkdir -p "$STUB"; : > "$ORCA_LOG"
  rm -f "$HOME/.claude/orchestrator-claude-limits"; rm -rf "$HOME/.codex"
  cp_file="$ws/state/continuation/T-1.tsv"; queue="$ws/state/resume/claude.queue"
  echo "--- $1"
}
claude_at() { printf 'five_hour 20 %s\nseven_day %s %s\n' "$(date -d '+1 hour' +%s)" "$1" "$2" > "$HOME/.claude/orchestrator-claude-limits"; }
claude_ready() { claude_at 20 "$(date -d '+2 hours' +%s)"; }
dispatch() { # dispatch <id> <liveness> <terminal> [<run>]
  printf '{"ok":true,"result":{"dispatchId":"%s","taskId":"task_%s","runId":"%s","state":"ready","liveness":"%s","terminal":"%s"}}\n' \
    "$1" "$1" "${4:-run_1}" "$2" "$3" > "$STUB/dispatch-$1.json"
}
terminals() { # terminals <handle>...
  local list="" h; for h in "$@"; do list+="${list:+,}{\"handle\":\"$h\"}"; done
  echo "{\"ok\":true,\"result\":{\"terminals\":[$list]}}" > "$STUB/terminals.json"
}
hit() { bash "$scripts/continuation.sh" hit "$ws" --task T-1 --dispatch ctx_a --terminal term_a --agent "${AGENT:-claude}" \
  --worktree path:repo/wt --step "3 of 5" --done "parser and tests" --next "wire the CLI flag" \
  -- --spec-file "$ws/task.md" --agent "${AGENT:-claude}" --worktree path:repo/wt; }
wake() { bash "$scripts/continuation.sh" wake "$ws" T-1; }
replay() { bash "$scripts/resume.sh" "$ws" --run "${1:-claude}"; }
field() { awk -F '\t' -v k="$2" '$1 == k { print substr($0, length(k) + 2) }' "$1"; }

workspace interrupted-dispatch
claude_at 99 "$(date -d '+2 hours' +%s)"
reset=$(date -u -d "@$(awk '$1 == "seven_day" { print $3 }' "$HOME/.claude/orchestrator-claude-limits")" +%Y-%m-%dT%H:%M:%SZ)
hit
[ "$(field "$cp_file" status)" = paused ] && [ "$(field "$cp_file" dispatch)" = ctx_a ] || fail "session not saved"
[ "$(field "$cp_file" terminal)" = term_a ] && [ "$(field "$cp_file" next)" = "wire the CLI flag" ] || fail "checkpoint not saved"
[ "$(field "$cp_file" resets_at)" = "$reset" ] || fail "reset not taken from the limits file"
want=$(( ($(date -u -d "$reset 5 minutes" +%s) + 59) / 60 * 60 ))  # the wake is rounded up to a whole minute
grep -q "^scheduled $(date -u -d "@$want" +%Y-%m-%dT%H:%M:%SZ)" <<< "$(field "$cp_file" wake)" || fail "wake not at reset + 5 min: $(field "$cp_file" wake)"
[ "$(wc -l < "$queue")" = 1 ] && grep -q 'continuation.sh wake' "$queue" || fail "wake not queued"
grep -Fq -- "--prompt This session only runs: bash \"$(cd "$scripts" && (pwd -W 2>/dev/null || pwd))/resume.sh\" \"$(cd "$ws" && (pwd -W 2>/dev/null || pwd))\" --run claude. A replay can take several minutes: run the command in the background or with a 10-minute timeout, and wait for it to finish before ending the turn. It does not take the folder's session lock, does no other work, and ends its turn after the command. --json" "$ORCA_LOG" || fail "the wake prompt did not name the owner's queue"
[ "$(live_automations)" = 1 ] || fail "not one automation"
ls "$ws/state/continuation/"*.tsv.* >/dev/null 2>&1 && fail "a temporary checkpoint was left"
claude_ready                                         # the window turned
dispatch ctx_a live term_a; terminals term_a
replay
[ "$(calls 'orchestration send --to term_a --type status --subject \[T-1\] continue --body-file')" = 1 ] || fail "continuation not sent to the live terminal"
[ "$(calls 'worker-start')" = 0 ] || fail "a second session was started"
[ "$(field "$cp_file" status)" = resumed ] && [ ! -s "$queue" ] && [ "$(live_automations)" = 0 ] || fail "wake not settled"
bash "$scripts/continuation.sh" done "$ws" T-1
[ ! -f "$cp_file" ] || fail "done kept the checkpoint"

workspace unknown-reset
hit                                                  # no limits file: the status line never saw them
grep -q '^unknown: no .*orchestrator-claude-limits' <<< "$(field "$cp_file" resets_at)" || fail "unknown reason not recorded"
grep -q '^unknown: no wake scheduled; woken by the next orchestrator start' <<< "$(field "$cp_file" wake)" || fail "unknown wake not recorded"
[ ! -s "$queue" ] && [ "$(calls 'automations create')" = 0 ] || fail "a wake was invented"
mkdir -p "$HOME/.codex/sessions/2026"
echo '{"type":"event","payload":{"rate_limits":{"primary":{"used_percent":99.0,"window_minutes":300}}}}' > "$HOME/.codex/sessions/2026/rollout-1.jsonl"
AGENT=codex hit
grep -q 'exhausted but its source gives no reset time' <<< "$(field "$cp_file" resets_at)" || fail "codex unknown reset not recorded"
[ "$(field "$cp_file" hits)" = 2 ] && [ -s "$ws/state/resume/codex.queue" ] || fail "exhausted codex window without a reset did not queue a backoff"
bash "$scripts/continuation.sh" show "$ws" | grep -q '^- T-1, paused (codex, 2 hit(s)): resets unknown' || fail "show does not list it"
reload=$(bash "$scripts/reload.sh" "$ws")
grep -q "^## Usage limit" <<< "$reload" && grep -q "^- T-1, paused (codex" <<< "$reload" || fail "reload does not show the checkpoint"
grep -q -- 'resume.sh .* --run codex' <<< "$reload" || fail "reload does not say how to run the backoff wake"
dispatch ctx_a live term_a; terminals term_a
previous_wake=$(field "$cp_file" wake)
expect_exit 3 replay codex
[ "$(field "$cp_file" status)" = paused ] || fail "unknown reset settled the checkpoint"
[ "$(calls 'orchestration send')" = 0 ] && [ "$(calls 'worker-start')" = 0 ] || fail "resumed into exhausted codex quota"
# Three creates: the hit's wake, the run's near retry (resume.sh --run), then the rearm.
[ "$(field "$cp_file" wake)" != "$previous_wake" ] && [ "$(calls 'automations create')" = 3 ] &&
  [ "$(wc -l < "$ws/state/resume/codex.queue")" = 1 ] || fail "unknown reset did not schedule a new wake"
grep -q '^unknown: .*gives no reset time' <<< "$(field "$cp_file" resets_at)" || fail "rearm lost the unknown reset reason"

workspace unreadable-quota-at-wake
hit
dispatch ctx_a exited term_a
started=$(date +%s)
wake > "$scratch/unknown-wake"
grep -Fq 'rearmed: quota is unreadable' "$scratch/unknown-wake" || fail "unreadable quota gave no wake reason"
[ "$(field "$cp_file" status)" = paused ] && [ "$(live_automations)" = 1 ] && [ "$(wc -l < "$queue")" = 1 ] || fail "unreadable quota did not keep one wake queued"
scheduled=$(field "$cp_file" wake); scheduled=${scheduled#scheduled }; scheduled=${scheduled%% *}
epoch=$(date -d "$scheduled" +%s)
[ "$epoch" -ge "$(( started + 3600 ))" ] && [ "$epoch" -le "$(( $(date +%s) + 3660 ))" ] || fail "unknown wake is not about an hour away"
[ "$(calls 'worker-show')" = 0 ] && [ "$(calls 'worker-start')" = 0 ] && [ "$(calls 'orchestration send')" = 0 ] || fail "unreadable quota resumed the task"

workspace overlapping-wakes
claude_at 99 "$(date -d '+2 hours' +%s)"; hit; claude_ready
dispatch ctx_a live term_a; terminals term_a
bash "$scripts/lock.sh" take "$ws/state/continuation/T-1.lock" 0 --pid "$$"
wake | grep -q 'another wake holds' || fail "the held lock was not respected"
[ "$(calls 'orchestration send')" = 0 ] || fail "the second wake acted"
bash "$scripts/lock.sh" drop "$ws/state/continuation/T-1.lock" --pid "$$"
wake & wake & wait                                   # two fire at once: one acts
wake                                                 # and a late one only cleans up
[ "$(calls 'orchestration send')" = 1 ] && [ "$(calls 'worker-start')" = 0 ] || fail "more than one session acted"
[ "$(field "$cp_file" status)" = resumed ] && [ ! -s "$queue" ] && [ "$(live_automations)" = 0 ] || fail "overlap not cleaned up"
[ ! -d "$ws/state/continuation/T-1.lock" ] || fail "the lock was left"

workspace dispatch-checkpoint-aliases
claude_at 99 "$(date -d '+2 hours' +%s)"
hit
launch_record="$ws/state/launches/ctx_a.argv"
mkdir -p "$(dirname "$launch_record")"
printf 'dispatch\tctx_a\nterminal\tterm_a\nagent\tclaude\nname\tworker-name\nargv\t--agent claude --spec x --task-title T-1\n' > "$launch_record"
dispatch ctx_a live term_a; terminals term_a
bash "$scripts/continuation.sh" scan "$ws"
[ ! -e "$ws/state/continuation/worker-name.tsv" ] && [ "$(wc -l < "$queue")" = 1 ] || fail "scan duplicated a worker hit"
[ "$(field "$cp_file" next)" = 'wire the CLI flag' ] || fail "scan lost the worker's checkpoint notes"
# Old state can contain a second file and queued wake, with an older status timestamp.
alias_file="$ws/state/continuation/.worker-alt.tsv"
awk -F '\t' 'BEGIN { OFS = "\t" } $1 == "task" { $2 = ".worker-alt" }
  $1 == "status_at" { $2 = "2000-01-01T00:00:00Z" } { print }' "$cp_file" > "$alias_file"
bash "$scripts/resume.sh" "$ws" --provider claude "$(date -u -d '+3 hours' +%Y-%m-%dT%H:%M:%SZ)" \
  bash "$scripts/continuation.sh" wake "$ws" .worker-alt
bash "$scripts/continuation.sh" scan "$ws"
[ "$(field "$alias_file" status)" = superseded ] && [ "$(wc -l < "$queue")" = 1 ] || fail "scan did not retire the older duplicate"
[ "$(field "$cp_file" status)" = paused ] && grep -q ' T-1$' "$queue" || fail "scan dropped the newer checkpoint's wake"
claude_ready
dispatch ctx_a exited term_a
bash "$scripts/continuation.sh" wake "$ws" .worker-alt
replay
[ "$(calls 'worker-start')" = 1 ] && [ ! -s "$queue" ] || fail "duplicate checkpoint led to an extra start"

workspace scan-launch-task-arguments
claude_at 99 "$(date -d '+2 hours' +%s)"
mkdir -p "$ws/state/launches"
printf 'agent\tclaude\nname\tworker-name\nargv\t--agent claude --spec --task=fake --task-title T-1\n' > "$ws/state/launches/ctx_a.argv"
printf 'agent\tclaude\nname\tother-worker\nargv\t--agent claude --task=task_b\n' > "$ws/state/launches/ctx_b.argv"
dispatch ctx_a live term_a; dispatch ctx_b live term_b
bash "$scripts/continuation.sh" scan "$ws"
[ "$(field "$cp_file" dispatch)" = ctx_a ] || fail "scan ignored the launch task title"
[ "$(field "$ws/state/continuation/task_b.tsv" dispatch)" = ctx_b ] || fail "scan ignored the launch task ID"
bash "$scripts/continuation.sh" hit "$ws" --task another-name --dispatch ctx_a --terminal term_a --agent claude \
  --next 'real checkpoint' -- --agent claude --spec x
[ ! -e "$ws/state/continuation/another-name.tsv" ] && [ "$(field "$cp_file" next)" = 'real checkpoint' ] || fail "hit did not reuse the scanned checkpoint"

workspace hit-launch-record
mkdir -p "$ws/state/launches"
printf -v recorded '%q ' --agent claude --spec-file "$ws/file with spaces.md" --task-title 'Review the task'
recorded=${recorded% }
printf 'dispatch\tctx_a\r\nargv\t%s\r\n' "$recorded" > "$ws/state/launches/ctx_a.argv"
bash "$scripts/continuation.sh" hit "$ws" --task T-1 --dispatch ctx_a --terminal term_a --agent claude --next 'resume the work'
[ "$(field "$cp_file" argv)" = "$recorded" ] || fail "hit without argv lost the recorded launch arguments"

workspace expired-terminal
claude_at 99 "$(date -d '+2 hours' +%s)"; hit; claude_ready
launch_record="$ws/state/launches/ctx_a.argv"
mkdir -p "$(dirname "$launch_record")"
printf 'dispatch\tctx_a\nterminal\tterm_a\nagent\tclaude\nname\tT-1\nargv\t--agent claude --spec x\n' > "$scratch/old-launch"
cp "$scratch/old-launch" "$launch_record"
dispatch ctx_a exited term_a; terminals term_a term_other
replay
[ "$(calls 'orchestration send')" = 0 ] && [ "$(calls 'orchestration worker-start')" = 1 ] || fail "no new session from the checkpoint"
grep -q 'worker-start --spec-file .*T-1.resume-spec.md --agent claude --worktree path:.*/repo/wt' "$ORCA_LOG" || fail "start arguments: $(grep worker-start "$ORCA_LOG")"
grep -qx 'Original task specification.' "$ws/state/continuation/T-1.resume-spec.md" || fail "original spec missing"
grep -qx 'Resume task T-1 from your files and the checkpoint.' "$ws/state/continuation/T-1.resume-spec.md" || fail "spec"
grep -q -- '- next: wire the CLI flag' "$ws/state/continuation/T-1.resume-spec.md" || fail "spec has no checkpoint"
[ "$(field "$cp_file" dispatch)" = ctx_new ] && [ "$(field "$cp_file" terminal)" = term_new ] || fail "new session not recorded"
[ "$(field "$cp_file" previous_dispatch)" = ctx_a ] && [ "$(field "$cp_file" status)" = resumed ] || fail "previous dispatch not kept"
[ ! -s "$queue" ] || fail "queue not emptied"
[ ! -e "$launch_record" ] || fail "replacement kept the old launch record"
cp "$cp_file" "$scratch/resumed-checkpoint"
# Simulate a retained record from before the fix, with the old terminal still showing the limit.
cp "$scratch/old-launch" "$launch_record"
: > "$ORCA_LOG"
bash "$scripts/continuation.sh" scan "$ws" > "$scratch/scan-out"
[ ! -s "$scratch/scan-out" ] && [ ! -s "$ORCA_LOG" ] || fail "scan acted on a replaced dispatch"
hit
cmp -s "$cp_file" "$scratch/resumed-checkpoint" || fail "stale dispatch changed the resumed checkpoint"
wake
[ "$(calls 'worker-start')" = 0 ] && [ "$(calls 'orchestration send')" = 0 ] || fail "replaced dispatch was resumed again"

# a live dispatch whose terminal is gone is not guessed at
workspace live-without-terminal
claude_at 99 "$(date -d '+2 hours' +%s)"; hit; claude_ready
dispatch ctx_a live term_a; terminals term_other
expect_exit 1 wake
[ "$(calls 'orchestration send')" = 0 ] && [ "$(calls 'worker-start')" = 0 ] && [ "$(field "$cp_file" status)" = paused ] || fail "acted on an ambiguous session"

workspace repeated-exhaustion
claude_at 99 "$(date -d '+2 hours' +%s)"; hit
claude_at 99 "$(date -d '+5 hours' +%s)"            # at the wake, the weekly limit moved on
dispatch ctx_a exited term_a
expect_exit 3 replay
[ "$(calls 'worker-start')" = 0 ] && [ "$(calls 'orchestration send')" = 0 ] || fail "resumed into an exhausted limit"
[ "$(wc -l < "$queue")" = 1 ] && [ "$(live_automations)" = 1 ] || fail "not rearmed once: $(cat "$queue")"
grep -q "^scheduled $(date -u -d "@$(( $(awk '$1 == "seven_day" { print $3 }' "$HOME/.claude/orchestrator-claude-limits") + 300 ))" +%Y-%m-%dT%H:%M:%SZ)" <<< "$(field "$cp_file" wake)" || fail "rearm time: $(field "$cp_file" wake)"
hit                                                  # the session reports the limit again
[ "$(field "$cp_file" hits)" = 2 ] && [ "$(wc -l < "$queue")" = 1 ] && [ "$(live_automations)" = 1 ] || fail "a second hit made a second wake"
claude_ready
replay
[ "$(calls 'orchestration worker-start')" = 1 ] && [ ! -s "$queue" ] && [ "$(live_automations)" = 0 ] || fail "rearmed wake did not resume once"

workspace missing-original-spec
claude_at 99 "$(date -d '+2 hours' +%s)"; hit; claude_ready; rm "$ws/task.md"
dispatch ctx_a exited term_a
for attempt in 1 2 3; do
  expected=1; [ "$attempt" != 3 ] || expected=0  # Once dead, the replay has no work left.
  expect_exit "$expected" replay > "$scratch/retry" 2>&1
  grep -Fxq 'exit: 1' "$scratch/retry" && grep -Fq 'cannot read the original spec' "$scratch/retry" || fail "missing spec did not fail the wake"
  ! grep -q '^rearmed:' "$scratch/retry" && [[ "$(field "$cp_file" wake)" == 'failed: '* ]] || fail "missing spec rearmed the wake"
  [ "$(field "$cp_file" prestart_failures)" = "$attempt" ] || fail "missing spec was not counted"
done
grep -Fq 'failed 3 times, last exit 1' "$ws/state/resume/claude.dead" || fail "missing spec did not reach the dead queue"
[ ! -s "$queue" ] && [ "$(live_automations)" = 0 ] && [ "$(calls 'worker-start')" = 0 ] || fail "dead wake retained a queue entry or automation, or started a worker"

workspace launch-lock-timeout
claude_at 99 "$(date -d '+2 hours' +%s)"; hit; claude_ready
dispatch ctx_a exited term_a
bash "$scripts/lock.sh" take "$ws/state/.launch.lock" 0 --pid "$$"
for attempt in 1 2 3; do
  expected=3; [ "$attempt" != 3 ] || expected=1
  ORCHESTRATOR_LOCK_TIMEOUT=0 expect_exit "$expected" replay > "$scratch/retry" 2>&1
  grep -Fxq "exit: $expected" "$scratch/retry" && grep -Fq 'held by pid' "$scratch/retry" || fail "lock timeout did not report the expected wake exit"
  [ "$(field "$cp_file" status)" = paused ] && [ "$(field "$cp_file" prestart_failures)" = "$attempt" ] &&
    [ -z "$(field "$cp_file" launch_pending_at)" ] || fail "lock timeout left the checkpoint inconsistent"
  if [ "$attempt" = 3 ]; then
    ! grep -q '^rearmed:' "$scratch/retry" && grep -Fq 'transient retry limit reached' "$scratch/retry" || fail "third lock timeout rearmed the wake"
  else
    grep -q '^rearmed:' "$scratch/retry" && [ "$(live_automations)" = 1 ] || fail "lock timeout did not rearm the wake"
    [ ! -s "$ws/state/resume/claude.failures" ] || fail "replay counted a transient retry as a failed wake"
  fi
done
bash "$scripts/lock.sh" drop "$ws/state/.launch.lock" --pid "$$"
grep -q '^1[[:blank:]]' "$ws/state/resume/claude.failures" && [ "$(calls 'worker-start')" = 0 ] || fail "replay did not charge the third lock timeout"

# Inner launch refusals are distinct from the quota check that runs at the start of wake.
saved_scripts=$scripts
mkdir -p "$scratch/test-skill"
cp -R "$scripts" "$scratch/test-skill/scripts"
scripts="$scratch/test-skill/scripts"
cat > "$scripts/launch.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${HOLD_LAUNCH:-0}" = 1 ]; then
  : > "$STUB/launch-ready"
  command -p sleep 5
  exec bash "$REAL_LAUNCH" "$@"
fi
awk -F '\t' '$1 == "status" { print $2 }' "$1/state/continuation/T-1.tsv" >> "$STUB/status-during-launch"
if [ "$LAUNCH_EXIT" = 3 ]; then
  printf 'launch.sh: refused in test\r\nreset-at: %s (not queued)\r\n' "$LAUNCH_RESET"
else
  echo 'launch.sh: invalid arguments in test' >&2
fi
exit "$LAUNCH_EXIT"
EOF
workspace pre-orca-launch-failures
claude_at 99 "$(date -d '+2 hours' +%s)"; hit; claude_ready
dispatch ctx_a exited term_a
reset=$(date -u -d '+3 hours' +%Y-%m-%dT%H:%M:%SZ)
LAUNCH_EXIT=3 LAUNCH_RESET="$reset" expect_exit 3 replay > "$scratch/refusal"
grep -Fq 'launch.sh: refused in test' "$scratch/refusal" || fail "quota refusal was not reported"
grep -q "^scheduled $reset " <<< "$(field "$cp_file" wake)" || fail "wake did not use the reset printed by launch"
LAUNCH_EXIT=2 expect_exit 1 replay > "$scratch/retry" 2>&1
grep -Fxq 'exit: 1' "$scratch/retry" && grep -Fq 'launch.sh exited 2' "$scratch/retry" || fail "permanent launch refusal was not reported"
! grep -q '^rearmed:' "$scratch/retry" && [ "$(field "$cp_file" prestart_failures)" = 2 ] || fail "permanent launch refusal rearmed the wake"
[ "$(grep -cx paused "$STUB/status-during-launch")" = 2 ] && [ "$(calls 'worker-start')" = 0 ] || fail "checkpoint changed before Orca accepted a start"

workspace unrelated-hit-during-wake
# Keep directory lock contention in the timing test without the cost of starting the
# host and PID probes in lock.sh. The launch-lock test above uses the real lock.sh.
mv "$scripts/lock.sh" "$scripts/lock-real.sh"
cat > "$scripts/lock.sh" <<'EOF'
#!/usr/bin/env bash
case "$2" in
  */state/continuation/*) ;;
  *) exec bash "${0%/*}/lock-real.sh" "$@" ;;
esac
case "$1" in
  take)
    deadline=$(( SECONDS + $3 ))
    until mkdir -- "$2" 2>/dev/null; do
      [ "$SECONDS" -lt "$deadline" ] || exit 1
      command -p sleep .05
    done ;;
  drop) rmdir -- "$2" ;;
  *) exit 2 ;;
esac
EOF
claude_ready; hit
dispatch ctx_a exited term_a
HOLD_LAUNCH=1 REAL_LAUNCH="$saved_scripts/launch.sh" wake > "$scratch/slow-wake" 2>&1 & waking=$!
deadline=$(( SECONDS + 60 ))
until [ -f "$STUB/launch-ready" ]; do
  kill -0 "$waking" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ] || fail "slow wake did not reach launch: $(cat "$scratch/slow-wake")"
  command -p sleep .05
done
started=$(date +%s%3N)
bash "$scripts/continuation.sh" hit "$ws" --task T-2 --dispatch ctx_b --terminal term_b --agent claude \
  --next 'continue the other task' -- --agent claude --spec 'other task' > "$scratch/unrelated-hit"
elapsed=$(( $(date +%s%3N) - started ))
wait "$waking" || fail "slow wake did not finish: $(cat "$scratch/slow-wake")"
[ "$elapsed" -lt 3000 ] || fail "unrelated hit took ${elapsed}ms during the slow launch"
[ "$(field "$ws/state/continuation/T-2.tsv" status)" = paused ] || fail "unrelated hit did not save its checkpoint"
scripts=$saved_scripts

workspace accepted-start-unknown
claude_ready; hit
dispatch ctx_a exited term_a
START_UNKNOWN=1 expect_exit 1 wake
[ "$(field "$cp_file" status)" = resuming ] && [ "$(field "$cp_file" dispatch)" = ctx_new ] &&
  [ "$(field "$cp_file" previous_dispatch)" = ctx_a ] || fail "uncertain accepted dispatch was not saved"
expect_exit 1 wake
[ "$(calls 'worker-start')" = 1 ] || fail "an accepted dispatch was immediately retried"

workspace partial-completion
claude_at 99 "$(date -d '+2 hours' +%s)"; hit; claude_ready
dispatch ctx_a exited term_a run_9
echo '{"ok":true,"result":{"runId":"run_9","tasks":[{"id":"task_ctx_a","status":"completed"}]}}' > "$STUB/tasks-run_9.json"
replay
[ ! -f "$cp_file" ] && [ ! -s "$queue" ] || fail "completed task not cleaned up"
[ "$(calls 'orchestration send')" = 0 ] && [ "$(calls 'worker-start')" = 0 ] || fail "the wake acted on a completed task"
# done before the wake: the wake and its automation go too, and a late wake is a no-op
claude_at 99 "$(date -d '+2 hours' +%s)"; hit
bash "$scripts/continuation.sh" done "$ws" T-1
[ ! -f "$cp_file" ] && [ ! -s "$queue" ] && [ "$(live_automations)" = 0 ] && [ ! -f "$ws/state/resume/claude.automation" ] || fail "done left the wake"
wake | grep -q 'no checkpoint for T-1' || fail "late wake not a no-op"

workspace schedule-failure
claude_at 99 "$(date -d '+2 hours' +%s)"
CREATE_FAIL=1 expect_exit 1 hit
grep -q '^failed: ' <<< "$(field "$cp_file" wake)" || fail "failure not recorded: $(field "$cp_file" wake)"
[ ! -s "$queue" ] || fail "the failed schedule left a wake queued"
hit
[ "$(live_automations)" = 1 ] && [ "$(wc -l < "$queue")" = 1 ] || fail "the second hit did not schedule a wake"
bash "$scripts/reload.sh" "$ws" | grep -q "^- claude: 1 queued command(s), automation at .*resume.sh .* --run claude" || fail "reload does not show the queued wake"

workspace quota-sources
claude_at 40 "$(date -d '-1 hour' +%s)"             # a window already turned is skipped
[ "$(bash "$scripts/quota.sh" claude | cut -f3)" = short ] || fail "turned window not skipped"
mkdir -p "$HOME/.codex/sessions/2026"
echo '{"payload":{"rate_limits":{"primary":{"used_percent":97.5,"resets_at":2000000000}}}}' > "$HOME/.codex/sessions/2026/rollout-2.jsonl"
[ "$(bash "$scripts/quota.sh" codex)" = "$(printf '97\t2000000000\tshort\tCodex'\''s own quota')" ] || fail "codex rollout"
expect_exit 1 bash "$scripts/quota.sh" cursor
AGENT=antigravity hit
grep -q 'antigravity quota not readable without a model turn' <<< "$(field "$cp_file" resets_at)" || fail "antigravity unknown reset"

echo 'Quota continuation tests passed'
