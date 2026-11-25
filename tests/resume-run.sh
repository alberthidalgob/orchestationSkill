#!/usr/bin/env bash
# Run with bash tests/resume-run.sh. Replay only the copied skill and scratch stubs.
set -eu
source_skill=$(cd "$(dirname "$0")/../.claude/skills/orchestrator" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
skill="$scratch/copied skill"
cp -R "$source_skill" "$skill"
native_skill=$(cd "$skill" && (pwd -W 2>/dev/null || pwd))
scripts="$skill/scripts"
export PATH="$scratch/bin:$PATH" TMPDIR="$scratch/tmp"
export ORCA_LOG="$scratch/orca" REPLAY_LOG="$scratch/replayed"
export UNALLOWED_LOG="$scratch/unallowed" UNALLOWED_TARGET="$scratch/never remove"
export REPLAY_VALUE="$scratch/value" QUOTA_TIME=2090-01-02T03:04:00Z
export FAIL_STDOUT='failed on stdout' FAIL_STDERR='failed on stderr' FAIL_EXIT=1
export START_RECEIPT='(whole answer: /tmp/a.json)' WAKE_FAIL_EXIT=3
export CUT_MARK="$scratch/cut once" REPLAY_PID=
automation=bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb
mkdir -p "$scratch/bin" "$TMPDIR"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ORCA_LOG"
case "$1 $2" in
  'automations list')
    [ -z "${LIST_FAIL:-}" ] || exit 1
    echo '{"ok":true,"result":{"automations":[],"items":[],"orphanCount":0}}' ;;
  'automations create')
    echo '{"ok":true,"id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","result":{"automation":{"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","name":"orchestrator-resume fixture claude"}}}' ;;
  'automations remove')
    removed=true
    [ -z "${REMOVE_FAIL:-}" ] || removed=false
    printf '{"ok":true,"result":{"removed":%s,"id":"%s"}}\n' "$removed" "$3" ;;
  *) exit 99 ;;
esac
EOF
cat > "$scratch/bin/bash" <<'EOF'
#!/bin/bash
if [ "${1:-}" = /tmp/x.sh ]; then echo 'bash /tmp/x.sh' >> "$UNALLOWED_LOG"; exit 99; fi
exec /bin/bash "$@"
EOF
cat > "$scratch/bin/rm" <<'EOF'
#!/usr/bin/env bash
if [ "${*: -1}" = "$UNALLOWED_TARGET" ]; then echo 'rm -rf' >> "$UNALLOWED_LOG"; exit 99; fi
command -p rm "$@"
EOF
cat > "$scripts/launch.sh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == *" workspace" ]] || exit 99
printf 'launch %s\n' "$2" >> "$REPLAY_LOG"
case "$2" in
  fail) printf '%s\n' "$FAIL_STDOUT"; printf '%s\n' "$FAIL_STDERR" >&2; exit "$FAIL_EXIT" ;;
  ambiguous) printf '%s\n' "$START_RECEIPT"; exit "$FAIL_EXIT" ;;
  quota) printf '%s\r\n' "$QUOTA_TIME" > "$ORCHESTRATOR_RESUME_QUOTA"; exit 3 ;;
  capture) printf '%s' "$3" > "$REPLAY_VALUE" ;;
esac
EOF
cat > "$scripts/continuation.sh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" = wake && "$2" == *" workspace" ]] || exit 99
printf 'wake %s\n' "$3" >> "$REPLAY_LOG"
[ "$3" != fail ] || exit "$WAKE_FAIL_EXIT"
if [ "$3" = cut ] && [ ! -e "$CUT_MARK" ]; then : > "$CUT_MARK"; kill -TERM "$REPLAY_PID"; fi
EOF
chmod +x "$scratch/bin/"*

fail() { echo "FAIL: $*" >&2; exit 1; }
workspace() {
  ws="$scratch/$1 workspace"
  base="$ws/state/resume/claude"
  queue="$base.queue"
  mkdir -p "$ws/state/resume"
  printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"
  : > "$ORCA_LOG"
  : > "$REPLAY_LOG"
}
command_line() {
  local words
  printf -v words '%q ' "$@"
  printf '%s\n' "${words% }"
}
resume() { bash "$scripts/resume.sh" "$ws" "$@"; }
expect_exit() {
  local want=$1 rc=0
  shift
  out=$("$@" 2>&1) || rc=$?
  [ "$rc" = "$want" ] || fail "expected exit $want, got $rc: $out"
}
summary() { grep -Fxq "run: $*" <<< "$out" || fail "wrong summary: $out"; }
expected_calls() { printf '%s\n' "$@" | cmp -s - "$REPLAY_LOG" || fail "wrong replay calls: $(cat "$REPLAY_LOG")"; }

# T14: a pre-start launch failure gets three attempts without holding up its successor.
workspace retry
first=$(command_line bash "$scripts/launch.sh" "$ws" fail)
second=$(command_line bash "$native_skill/scripts/launch.sh" "$ws" second)
printf '%s\r\n' "$first" "$second" > "$queue"
expect_exit 1 resume --run
expected_calls 'launch fail' 'launch second'
grep -Fxq 'failed on stdout' <<< "$out" && grep -Fxq 'failed on stderr' <<< "$out" || fail 'output was lost'
summary '1 done, 1 kept, 0 dead, 0 reconcile'
[ "$(cat "$queue")" = "$first" ] && [ "$(cat "$base.failures")" = "1"$'\t'"$first" ] || fail 'first failure was not retained and counted'
[ "$(cat "$base.backoff")" = 1 ] && [ -s "$base.automation" ] || fail 'first retry was not scheduled'
expect_exit 1 resume --run
[ "$(cat "$base.failures")" = "2"$'\t'"$first" ] && [ "$(cat "$base.backoff")" = 2 ] || fail 'second failure was not counted'
expect_exit 0 resume --run
expected_calls 'launch fail' 'launch second' 'launch fail' 'launch fail'
summary '0 done, 0 kept, 1 dead, 0 reconcile'
grep -Fq $'\tfailed 3 times, last exit 1\t'"$first" "$base.dead" || fail 'third failure was not recorded'
[ ! -s "$queue" ] && [ ! -s "$base.failures" ] || fail 'dead line or its count was retained'
grep -Fxq "attention: $(cd "$ws" && (pwd -W 2>/dev/null || pwd))/state/resume/claude.dead" <<< "$out" || fail 'missing dead notice'

# T15: reject other commands and shell syntax even with an allowed prefix.
workspace allow-list
touch "$UNALLOWED_TARGET"
remove=$(command_line rm -rf "$UNALLOWED_TARGET")
value=$'quote \x27 followed by a newline\n$(literal); \\\n'
allowed=$(command_line bash "$scripts/launch.sh" "$ws" capture "$value")
wake=$(command_line bash "$scripts/continuation.sh" wake "$ws" 'two words')
printf '%s\n' 'bash /tmp/x.sh' "$allowed; $remove" "$allowed" "$remove" "$wake" > "$queue"
expect_exit 0 resume --run
expected_calls 'launch capture' 'wake two words'
printf '%s' "$value" | cmp -s - "$REPLAY_VALUE" || fail 'quoted argument changed during replay'
summary '2 done, 0 kept, 3 dead, 0 reconcile'
[ ! -s "$UNALLOWED_LOG" ] && [ -f "$UNALLOWED_TARGET" ] || fail 'an unallowed command ran'
for line in 'bash /tmp/x.sh' "$allowed; $remove" "$remove"; do
  grep -Fq $'\tnot allowed\t'"$line" "$base.dead" || fail "missing forbidden line: $line"
done

workspace ambiguous
first=$(command_line bash "$scripts/launch.sh" "$ws" ambiguous)
printf '%s\n' "$first" > "$queue"
expect_exit 0 resume --run
summary '0 done, 0 kept, 0 dead, 1 reconcile'
grep -Fxq '# start may have happened' "$base.reconcile" || fail 'missing reconcile reason'
grep -Fq $'\t1\t'"$first" "$base.reconcile" || fail 'missing exit or command in reconcile'
grep -q '^attention: .*claude\.reconcile$' <<< "$out" || fail 'missing reconcile notice'
[ ! -s "$queue" ] || fail 'uncertain start stayed queued'
expect_exit 0 resume --run
expected_calls 'launch ambiguous'

workspace interrupted-launch
first=$(command_line bash "$scripts/launch.sh" "$ws" interrupted)
wake=$(command_line bash "$scripts/continuation.sh" wake "$ws" next)
printf '%s\n' "# resume-in-flight: $first" "$wake" > "$queue"
expect_exit 0 resume --run
expected_calls 'wake next'
grep -Fxq '# interrupted run' "$base.reconcile" || fail 'missing interrupted launch reason'
grep -Fq $'\t-\t'"$first" "$base.reconcile" || fail 'missing interrupted launch'

workspace interrupted-wake
wake=$(command_line bash "$scripts/continuation.sh" wake "$ws" fail)
second=$(command_line bash "$scripts/launch.sh" "$ws" second)
printf '%s\n' "# resume-in-flight: $wake" "$second" > "$queue"
expect_exit 1 resume --run
expected_calls 'wake fail' 'launch second'
[ "$(cat "$queue")" = "$wake" ] && [ "$(cat "$base.failures")" = "1"$'\t'"$wake" ] || fail 'a wake with exit 3 and no time was not retained as a failure'

workspace quota
first=$(command_line bash "$scripts/launch.sh" "$ws" quota)
second=$(command_line bash "$scripts/launch.sh" "$ws" unrun)
printf '%s\n' "$first" "$second" > "$queue"
expect_exit 3 resume --run
expected_calls 'launch quota'
printf '%s\n' "$first" "$second" | cmp -s - "$queue" || fail 'quota replay changed the queue'
summary '0 done, 2 kept, 0 dead, 0 reconcile'
[ "$(grep -c '^automations create ' "$ORCA_LOG")" = 2 ] || fail 'quota replay did not create the near retry and the rearm'
grep -Fq " $QUOTA_TIME" "$base.automation" || fail 'the near retry was kept over the quota rearm'
grep -Fq -- "--by $QUOTA_TIME " "$ORCA_LOG" || fail 'quota rearm was scheduled for the wrong time'

workspace run-remove
printf '%s %s\r\n' "$automation" "$QUOTA_TIME" > "$base.automation"
REMOVE_FAIL=1 expect_exit 0 resume --run
[ "$(cat "$base.orphans")" = "$automation" ] && [ ! -e "$base.automation" ] || fail 'failed run removal did not clear the receipt and record an orphan'

workspace schedule-failure
first=$(command_line bash "$scripts/launch.sh" "$ws" existing)
printf '%s\n' "$first" > "$queue"
LIST_FAIL=1 expect_exit 1 resume "$QUOTA_TIME" bash "$scripts/launch.sh" "$ws" new
grep -Fxq "reset-at: $QUOTA_TIME (not queued)" <<< "$out" || fail 'failed schedule did not report rollback'
[ "$(cat "$queue")" = "$first" ] || fail 'failed schedule retained the new command or removed the existing one'
LIST_FAIL=1 expect_exit 1 resume "$QUOTA_TIME" bash "$scripts/launch.sh" "$ws" existing
[ "$(cat "$queue")" = "$first" ] || fail 'failed schedule removed a command from before the call'

workspace drop-remove
wake=$(command_line bash "$scripts/continuation.sh" wake "$ws" done)
printf '%s\r\n' "$wake" > "$queue"
printf '2\t%s\r\n' "$wake" > "$base.failures"
printf '%s %s\r\n' "$automation" "$QUOTA_TIME" > "$base.automation"
REMOVE_FAIL=1 expect_exit 0 resume --drop bash "$scripts/continuation.sh" wake "$ws" done
[ "$(cat "$base.orphans")" = "$automation" ] && [ ! -e "$base.automation" ] || fail 'failed drop removal did not clear the receipt and record an orphan'
[ ! -s "$queue" ] && [ ! -s "$base.failures" ] || fail 'drop kept the line or its count'

# A run cut on line 2 of 3 keeps its automation; the next run resumes from line 2 and
# never repeats line 1, then removes the automation.
workspace cut
printf '%s\n' "$(command_line bash "$scripts/launch.sh" "$ws" one)" \
  "$(command_line bash "$scripts/continuation.sh" wake "$ws" cut)" \
  "$(command_line bash "$scripts/launch.sh" "$ws" three)" > "$queue"
rc=0
out=$(bash -c 'export REPLAY_PID=$$; exec bash "$@"' cut "$scripts/resume.sh" "$ws" --run 2>&1) || rc=$?
[ "$rc" != 0 ] || fail "the cut run was not cut: $out"
grep -q '^note: 3 commands queued: run this in the background' <<< "$out" || fail "missing background note: $out"
expected_calls 'launch one' 'wake cut'
[ -s "$base.automation" ] || fail 'a cut run left no automation'
expect_exit 0 resume --run
expected_calls 'launch one' 'wake cut' 'wake cut' 'launch three'
summary '2 done, 0 kept, 0 dead, 0 reconcile'
[ ! -e "$base.automation" ] && [ ! -s "$queue" ] || fail 'a finished replay left its automation or queue'

# A --run that finds a live run lock (another run still replaying) leaves the queue alone,
# records no reconcile entry and keeps a retry armed.
workspace live-run
first=$(command_line bash "$scripts/launch.sh" "$ws" one)
second=$(command_line bash "$scripts/launch.sh" "$ws" two)
printf '# resume-in-flight: %s\n%s\n' "$first" "$second" > "$queue"
cp "$queue" "$scratch/live-run.queue"
mkdir "$base.run.lock"
printf 'pid=%s\nhost=%s\nstart=2026-01-01T00:00:00Z\ncmd=resume.sh\n' "$$" "$(hostname | tr -d '\r\n')" > "$base.run.lock/owner"
expect_exit 0 resume --run
grep -Fxq 'resume: a run is in progress' <<< "$out" || fail "missing in-progress notice: $out"
[ ! -s "$REPLAY_LOG" ] || fail "a run replayed while another held the run lock: $(cat "$REPLAY_LOG")"
cmp -s "$scratch/live-run.queue" "$queue" || fail 'a run changed the queue while another held the run lock'
[ ! -e "$base.reconcile" ] || fail 'the live in-flight line was moved to reconcile'
[ -s "$base.automation" ] && grep -q '^automations create ' "$ORCA_LOG" || fail 'no retry is armed after the live run'
[ -d "$base.run.lock" ] || fail 'the live run lock was removed'

echo 'Resume run tests passed'
