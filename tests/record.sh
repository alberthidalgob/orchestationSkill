#!/usr/bin/env bash
# Run with bash tests/record.sh. Scratch orchestrator folders, no network, no Orca.
# Covers record.sh: the D-ID/commit lock, stranded flushes, flush before a direct write.
set -u
rec=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)/record.sh
scratch=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$scratch"' EXIT
export HOME="$scratch/home" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$HOME"
unset ORCHESTRATOR_LOCK_TIMEOUT RECORD_LOCK_HELD RECORD_AT

fail() { echo "FAIL: $*" >&2; exit 1; }
n=0
newdir() { n=$((n + 1)); dir="$scratch/o $n"; mkdir -p "$dir"; echo '{}' > "$dir/.orchestrator.json"; git -C "$dir" init -q; }
decide() { printf 'ctx %s\n' "$2" | bash "$rec" "${@:3}" decision "$dir" "$1" "title $2" me no; }
count() { grep -c -- "$1" "$2" 2>/dev/null || true; }

# 1. two records in parallel, ten times: distinct IDs, no commit failure, every row present
newdir
for i in 1 2 3 4 5 6 7 8 9 10; do
  decide T-1 "a$i" > "$scratch/o1" 2> "$scratch/e1" &
  decide T-2 "b$i" > "$scratch/o2" 2> "$scratch/e2" &
  wait
  [ ! -s "$scratch/e1" ] && [ ! -s "$scratch/e2" ] || fail "round $i stderr: $(cat "$scratch/e1" "$scratch/e2")"
done
ids=$(grep -o '^- D-[0-9]*' "$dir/reports/decisions.md" | sort)
[ "$(echo "$ids" | wc -l)" = 20 ] || fail "expected 20 decision rows, got: $ids"
[ "$(echo "$ids" | sort -u | wc -l)" = 20 ] || fail "duplicate D-IDs: $ids"
[ -z "$(git -C "$dir" status --porcelain | grep -v orchestrator.json)" ] || fail "uncommitted files"
[ ! -e "$dir/state/.record.lock" ] || fail "lock left behind"
echo "ok 1 parallel records"

# 2. a flushing file of a dead pid is replayed once, and never twice
newdir
bash "$rec" --queue debug "$dir" "cmd one" "ans one"
bash "$rec" --queue debug "$dir" "cmd two" "ans two"
mv "$dir/state/pending-records" "$dir/state/pending-records.flushing.999999"
bash "$rec" flush "$dir" >/dev/null || fail "flush of the stranded file failed"
[ "$(count 'cmd one' "$dir/reports/debug.log")" = 1 ] && [ "$(count 'cmd two' "$dir/reports/debug.log")" = 1 ] || fail "rows not written once: $(cat "$dir/reports/debug.log")"
[ ! -e "$dir/state/pending-records.flushing.999999" ] || fail "stranded file kept"
bash "$rec" flush "$dir" >/dev/null || fail "second flush failed"
[ "$(wc -l < "$dir/reports/debug.log")" = 2 ] || fail "second flush duplicated rows"
echo "ok 2 stranded flush"

# 3. rows half written: no duplicates after recovery
newdir
printf 'x\n' | bash "$rec" --queue decision "$dir" T-1 "first" me no >/dev/null
printf 'y\n' | bash "$rec" --queue decision "$dir" T-1 "second" me no >/dev/null
cp "$dir/state/pending-records" "$scratch/q.copy"; cp -r "$dir/state/pending-records.d" "$scratch/q.d"
bash "$rec" flush "$dir" >/dev/null || fail "first flush failed"
# the killed flush: both rows already written, the flushing file still there (bodies too)
cp "$scratch/q.copy" "$dir/state/pending-records.flushing.999999"; cp -r "$scratch/q.d" "$dir/state/pending-records.d"
bash "$rec" flush "$dir" >/dev/null || fail "recovery flush failed"
[ "$(count '^- D-' "$dir/reports/decisions.md")" = 2 ] || fail "decisions duplicated: $(cat "$dir/reports/decisions.md")"
[ "$(count '^### D-' "$dir/reports/tasks/T-1/decisions.md")" = 2 ] || fail "decision bodies duplicated"
# a killed debug flush that had written its first row (progress marker says 1)
printf '%s\t-\tdebug\t%s\n' "2026-01-01 00:00" "$(printf '%q ' "$dir" "cmd a" "ans a")" > "$dir/state/pending-records.flushing.999998"
printf '%s\t-\tdebug\t%s\n' "2026-01-01 00:01" "$(printf '%q ' "$dir" "cmd b" "ans b")" >> "$dir/state/pending-records.flushing.999998"
echo 1 > "$dir/state/pending-records.flushing.999998.done"
bash "$rec" flush "$dir" >/dev/null || fail "debug recovery failed"
[ "$(count 'cmd a' "$dir/reports/debug.log")" = 0 ] && [ "$(count 'cmd b' "$dir/reports/debug.log")" = 1 ] || fail "marker not honoured"
echo "ok 3 half written"

# 4. lock: a dead owner is reclaimed, a live one is waited for, then exit 1 naming its pid
newdir
mkdir -p "$dir/state/.record.lock"; printf 'pid=999999\nhost=x\nstarted=x\ncommand=x\n' > "$dir/state/.record.lock/owner"
bash "$rec" debug "$dir" "after dead" "ok" || fail "dead owner not reclaimed"
[ "$(count 'after dead' "$dir/reports/debug.log")" = 1 ] || fail "row missing after reclaim"
sleep 60 & lp=$!
mkdir -p "$dir/state/.record.lock"; printf 'pid=%s\nhost=x\nstarted=x\ncommand=x\n' "$lp" > "$dir/state/.record.lock/owner"
rc=0; out=$(ORCHESTRATOR_LOCK_TIMEOUT=2 bash "$rec" debug "$dir" "blocked" "no" 2>&1) || rc=$?
kill "$lp" 2>/dev/null
[ "$rc" = 1 ] || fail "expected exit 1 for a live lock, got $rc: $out"
case "$out" in *"pid $lp"*) ;; *) fail "message does not name pid $lp: $out" ;; esac
[ "$(count blocked "$dir/reports/debug.log")" = 0 ] || fail "wrote under a held lock"
echo "ok 4 lock"

# 5. queued rows, then a direct write: the queued rows come first
newdir
bash "$rec" --queue debug "$dir" "queued one" "a"
bash "$rec" --queue debug "$dir" "queued two" "b"
bash "$rec" debug "$dir" "direct" "c" || fail "direct write failed"
order=$(grep -o 'queued one\|queued two\|direct' "$dir/reports/debug.log" | tr '\n' ',')
[ "$order" = "queued one,queued two,direct," ] || fail "order: $order"
[ "$(bash "$rec" pending "$dir")" = 0 ] || fail "queue not empty"
echo "ok 5 flush before a direct write"

# 6. a git index.lock that stays: the commit retries, then fails with a message
newdir
touch "$dir/.git/index.lock"
sleep() { :; }; export -f sleep
rc=0; out=$(bash "$rec" debug "$dir" "locked" "x" 2>&1) || rc=$?
unset -f sleep
[ "$rc" = 1 ] && case "$out" in *index.lock*) ;; *) false ;; esac || fail "index.lock: rc=$rc out=$out"

# 7. record.sh commit never commits the lock or flush leftovers
newdir
bash "$rec" debug "$dir" "seed" "x" || fail "seed failed"
echo x > "$dir/state/pending-records.flushing.1.done"; echo x > "$dir/state/pending-records.flushing.1.files"
echo new > "$dir/note.md"
bash "$rec" commit "$dir" "all" || fail "commit failed"
git -C "$dir" ls-files | grep -q 'note.md' || fail "commit did not commit the folder (lock test inconclusive)"
git -C "$dir" ls-files | grep -q 'record.lock\|flushing' && fail "lock or flushing file committed: $(git -C "$dir" ls-files)"
echo "ok 7 lock not committed"

echo "all record.sh cases passed"
