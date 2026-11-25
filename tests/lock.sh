#!/usr/bin/env bash
# Run with bash tests/lock.sh. The launch test uses only a stub Orca.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
live= first= second=
cleanup() {
  local pid
  for pid in "$live" "$first" "$second"; do
    [ -n "$pid" ] || continue
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
  rm -rf "$scratch"
}
trap cleanup EXIT
export TMPDIR="$scratch/tmp" ORCA_LOG="$scratch/orca.log"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin" "$TMPDIR"
unset ORCHESTRATOR_RESUME_QUOTA

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ORCA_LOG"
[ "$1 $2" = 'orchestration worker-start' ] || exit 99
echo '{"ok":true,"result":{"dispatchId":"ctx_stub"}}'
EOF
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
lock() { bash "$scripts/lock.sh" "$@"; }
host=$(hostname | tr -d '\r\n')
start=2000-01-01T00:00:00Z
fixture() {
  mkdir -p "$1"
  printf 'pid=%s\r\nhost=%s\r\nstart=%s\r\ncmd=%s\r\n' "$2" "${3:-$host}" "$start" "${4:-fixture command}" > "$1/owner"
}
recorded_pid() { lock owner "$1" | sed -n 's/^pid=//p'; }

# T22a: a dead local owner is reclaimed, and the new owner can drop it.
bash -c 'exit 0' & dead=$!
wait "$dead"
if kill -0 "$dead" 2>/dev/null; then fail "dead fixture pid $dead is still running"; fi
dir="$scratch/dead owner"
fixture "$dir" "$dead"
lock take "$dir" 2 --pid "$$" || fail 'dead local owner was not reclaimed'
[ "$(recorded_pid "$dir")" = "$$" ] || fail 'new owner was not recorded'
lock owner "$dir" | grep -Eq '^start=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' || fail 'start is not ISO UTC'
lock owner "$dir" | grep -Eq '^cmd=.+$' || fail 'owner command was not recorded'
lock drop "$dir" --pid "$dead" && fail 'non-owner drop succeeded'
[ "$(recorded_pid "$dir")" = "$$" ] || fail 'non-owner drop changed the lock'
lock drop "$dir" --pid "$$" || fail 'owner drop failed'
[ ! -e "$dir" ] || fail 'owner drop left the lock'
lock owner "$dir" && fail 'absent lock reported an owner'

# T22b: a live owner times out with its full record in the diagnostic.
dir="$scratch/live owner"
sleep 30 & live=$!
fixture "$dir" "$live"
began=$SECONDS
status=0
out=$(lock take "$dir" 2 2>&1) || status=$?
[ "$status" = 1 ] || fail "live lock exited $status"
[ "$((SECONDS - began))" -le 3 ] || fail 'live lock took longer than three seconds to time out'
[ "$out" = "lock.sh: $dir held by pid $live on $host since $start: fixture command" ] || fail "live owner diagnostic: $out"
kill "$live"; wait "$live" 2>/dev/null || true
live=

# Git Bash must also recognize a live process referenced by its Windows PID.
case $(uname -s) in
  MINGW*|MSYS*|CYGWIN*)
    sleep 30 & live=$!
    for attempt in 1 2 3; do
      native=$(ps -W | awk -v pid="$live" '$1 == pid && /[/]sleep(\.exe)?$/ { print $4; exit }')
      [ -z "$native" ] || break
      sleep 1
    done
    [ -n "$native" ] || fail 'could not find Windows PID for sleep'
    fixture "$dir" "$native"
    lock take "$dir" 0 --pid "$$" > "$scratch/native" 2>&1 && fail 'live Windows PID was reclaimed'
    [ "$(recorded_pid "$dir")" = "$native" ] || fail 'native owner was replaced'
    kill "$live"; wait "$live" 2>/dev/null || true
    live= ;;
esac

# A remote owner cannot be reclaimed based on the local process table.
dir="$scratch/remote owner"
fixture "$dir" "$dead" "$host.remote"
status=0
out=$(lock take "$dir" 0 --pid "$$" 2>&1) || status=$?
[ "$status" = 1 ] && [[ $out == *"pid $dead on $host.remote since $start"* ]] || fail "remote owner diagnostic: $out"
lock drop "$dir" --force || fail 'force drop failed'
[ ! -e "$dir" ] || fail 'force drop left the lock'

# T18: test both initial acquisition and simultaneous attempts at recovery.
sleep 30 & first=$!
sleep 30 & second=$!
for state in free stale; do
  dir="$scratch/contended $state"
  [ "$state" = free ] || fixture "$dir" "$dead"
  lock take "$dir" 1 --pid "$first" > "$scratch/first" 2>&1 & taking_first=$!
  lock take "$dir" 1 --pid "$second" > "$scratch/second" 2>&1 & taking_second=$!
  one=0 two=0
  wait "$taking_first" || one=$?
  wait "$taking_second" || two=$?
  case $one:$two in
    0:1) winner=$first loser=$second ;;
    1:0) winner=$second loser=$first ;;
    *) fail "$state lock exit statuses were $one and $two: $(cat "$scratch/first" "$scratch/second")" ;;
  esac
  [ "$(recorded_pid "$dir")" = "$winner" ] || fail "$state lock did not retain the winner"
  lock drop "$dir" --pid "$winner" || fail "$state lock winner could not drop it"
  lock take "$dir" 1 --pid "$loser" || fail "$state lock loser could not acquire after drop"
  lock drop "$dir" --pid "$loser" || fail "$state lock loser could not drop it"
done

# T17: interrupted publication is reclaimable after the grace period.
for state in missing empty; do
  dir="$scratch/$state owner"
  mkdir "$dir"
  [ "$state" = missing ] || : > "$dir/owner"
  lock take "$dir" 0 > "$scratch/fresh" 2>&1 && fail "fresh lock with $state owner was reclaimed"
  [ -d "$dir" ] && [ ! -s "$dir/owner" ] || fail "fresh lock with $state owner was modified"
  touch -d '2000-01-01 00:00:00' "$dir" 2>/dev/null || touch -t 200001010000 "$dir"
  lock take "$dir" 1 || fail "old lock with $state owner was not reclaimed"
  [ "$(recorded_pid "$dir")" = "$$" ] || fail 'default owner pid was not recorded'
  lock drop "$dir" || fail 'default owner could not drop the lock'
done

ws="$scratch/launch super"
fixture "$ws/state/.launch.lock" "$dead"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"
bash "$scripts/launch.sh" "$ws" --no-resume --provider stub --spec 'test launch' || fail 'launch did not recover its stale lock'
grep -qx 'orchestration worker-start --spec test launch --json --environment local' "$ORCA_LOG" || fail 'launch did not reach the stub'
[ ! -e "$ws/state/.launch.lock" ] || fail 'launch did not drop the lock on exit'

echo 'Lock tests passed'
