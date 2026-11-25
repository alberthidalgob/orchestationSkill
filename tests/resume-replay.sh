#!/usr/bin/env bash
# Run with bash tests/resume-replay.sh. Uses scratch state and a stubbed Orca.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home"
export REPLAY_LOG="$scratch/commands" ORCA_LOG="$scratch/orca"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin" "$TMPDIR" "$HOME/.claude"

printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$scratch/bin/sleep"
printf '%s\n' '#!/usr/bin/env bash' 'echo "$1 $2" >> "$ORCA_LOG"' \
  'case "$1 $2" in' \
  '  "orchestration worker-start")' \
  '    if [ "$3" = --spec ]; then' \
  '      printf "%s\n" "$4" >> "$REPLAY_LOG"' \
  '      if [ "$4" = interrupted ]; then kill -TERM "$REPLAY_PID"; fi' \
  '      if [ "$4" = tail ]; then exit 0; fi' \
  '    fi' \
  '    exit "${START_EXIT:-0}" ;;' \
  '  "automations create") echo '\''{"ok":true,"id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","result":{"automation":{"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","name":"orchestrator-resume fixture claude"}}}'\'' ;;' \
  '  "automations list") echo '\''{"ok":true,"result":{"automations":[],"items":[],"orphanCount":0}}'\'' ;;' \
  '  "automations remove") printf '\''{"ok":true,"result":{"removed":true,"id":"%s"}}\n'\'' "$3" ;;' \
  '  *) exit 99 ;;' 'esac' > "$scratch/bin/orca"
chmod +x "$scratch/bin/sleep" "$scratch/bin/orca"

workspace() {
  ws="$scratch/$1"
  mkdir -p "$ws/state/resume"
  printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"
  queue="$ws/state/resume/claude.queue"
  : > "$ORCA_LOG"
  : > "$REPLAY_LOG"
}
enqueue() { bash "$scripts/resume.sh" "$ws" '2099-01-01T00:00:00Z' "$@"; }
replay() { bash "$scripts/resume.sh" "$ws" --run; }
expect_exit() {
  local expected=$1 actual=0
  shift
  "$@" || actual=$?
  if [ "$actual" != "$expected" ]; then
    echo "Expected exit $expected, got $actual" >&2
    exit 1
  fi
}

workspace held-lock
mkdir "$ws/state/.launch.lock"
touch -d '20 minutes ago' "$ws/state/.launch.lock"
bash "$scripts/launch.sh" "$ws" --agent example --spec test
[ ! -e "$ws/state/.launch.lock" ] && grep -qx 'orchestration worker-start' "$ORCA_LOG" || exit 1

workspace live-lock
(
  command -p sleep 30 & owner=$!
  trap 'kill "$owner" 2>/dev/null || true; wait "$owner" 2>/dev/null || true' EXIT
  bash "$scripts/lock.sh" take "$ws/state/.launch.lock" 0 --pid "$owner"
  out=$(ORCHESTRATOR_LOCK_TIMEOUT=0 expect_exit 1 bash "$scripts/launch.sh" "$ws" --agent example --spec test 2>&1) || {
    printf '%s\n' "$out" >&2
    exit 1
  }
  if [[ $out != *"held by pid $owner on "* ]] || [ -s "$ORCA_LOG" ]; then
    printf 'Expected launch to stop at the live lock: %s\n' "$out" >&2
    exit 1
  fi
  grep -qx "pid=$owner" "$ws/state/.launch.lock/owner"
)

workspace interrupted
enqueue bash "$scripts/launch.sh" "$ws" --spec first --agent example
enqueue bash "$scripts/launch.sh" "$ws" --spec interrupted --agent example
enqueue bash "$scripts/launch.sh" "$ws" --spec tail --agent example
expect_exit 1 bash -c 'export REPLAY_PID=$$; exec bash "$@"' replay "$scripts/resume.sh" "$ws" --run
[ "$(wc -l < "$queue")" -eq 2 ]
grep -q '^# resume-in-flight: .*interrupted' "$queue"
[ "$(cat "$REPLAY_LOG")" = "$(printf 'first\ninterrupted')" ]
replay
grep -qx '# interrupted run' "$ws/state/resume/claude.reconcile"
[ "$(cat "$REPLAY_LOG")" = "$(printf 'first\ninterrupted\ntail')" ] && [ ! -s "$queue" ] || exit 1

workspace legacy
printf '%s\n' 'echo legacy >> "$REPLAY_LOG"' > "$queue.running"
enqueue bash -c 'echo tail >> "$REPLAY_LOG"'
expect_exit 1 replay
[ -s "$queue.running" ] && [ -s "$queue" ] && [ ! -s "$REPLAY_LOG" ] || exit 1

workspace non-quota
enqueue bash "$scripts/launch.sh" "$ws" --agent example --spec test
enqueue bash "$scripts/launch.sh" "$ws" --spec tail --agent example
START_EXIT=3 replay
grep -q $'\t3\t.*launch.sh' "$ws/state/resume/claude.reconcile"
[ ! -s "$queue" ] && grep -qx tail "$REPLAY_LOG" || exit 1
replay
[ "$(grep -cx 'orchestration worker-start' "$ORCA_LOG")" -eq 2 ]

workspace quota
printf 'weekly 99 %s\n' "$(date -d '+2 hours' +%s)" > "$HOME/.claude/orchestrator-claude-limits"
enqueue bash "$scripts/launch.sh" "$ws" --spec test
enqueue bash "$scripts/launch.sh" "$ws" --spec tail
expect_exit 3 replay
[ "$(wc -l < "$queue")" -eq 2 ] && [ ! -s "$REPLAY_LOG" ] || exit 1
if grep -q '^# resume-in-flight:\|orchestration worker-start' "$queue" "$ORCA_LOG"; then exit 1; fi
[ "$(grep -cx 'automations create' "$ORCA_LOG")" -eq 4 ]
printf 'weekly 99 %s\n' "$(( $(date +%s) - 60 ))" > "$HOME/.claude/orchestrator-claude-limits"
replay
[ ! -s "$queue" ] && grep -qx tail "$REPLAY_LOG" || exit 1
echo 'Resume replay regressions passed'
