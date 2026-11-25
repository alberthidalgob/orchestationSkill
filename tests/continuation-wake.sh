#!/usr/bin/env bash
# Exercise continuation.sh with scratch checkpoints, readable quotas and a stubbed Orca.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home" STUB="$scratch/stub"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin" "$TMPDIR" "$HOME/.claude" "$STUB"
unset ORCHESTRATOR_RESUME_QUOTA

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
set -eu
printf -v call '%q ' "$@"
printf '%s\n' "${call% }" >> "$STUB/calls"
case "$1 $2" in
  'automations create')
    echo '{"id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","ok":true,"result":{"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","automation":{"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"}}}' ;;
  'automations list')
    echo '{"ok":true,"result":{"automations":[]}}' ;;
  'automations remove')
    echo '{"ok":true,"result":{"removed":true,"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"}}' ;;
  'orchestration worker-show')
    [ "${SHOW_EXIT:-0}" = 0 ] || exit "$SHOW_EXIT"
    cat "$STUB/worker.json" ;;
  'terminal list')
    echo '{"ok":true,"result":{"terminals":[{"handle":"term_current"}]}}' ;;
  'orchestration send')
    shift 2
    while [ $# -gt 1 ]; do
      if [ "$1" = --body-file ]; then cat -- "$2" > "$STUB/body"; break; fi
      shift
    done
    cat "$STUB/send.json" ;;
  'orchestration worker-start')
    printf '%s\n' "${call% }" > "$STUB/start-argv"
    cp -- "$CHECKPOINT" "$STUB/checkpoint-at-start"
    if [ "${HOLD_START:-0}" = 1 ]; then
      : > "$STUB/start-ready"
      until [ -f "$STUB/release-start" ]; do [ "$SECONDS" -lt 120 ] || exit 98; sleep .05; done
    fi
    cat "$STUB/start.json" ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
expect_exit() {
  local expected=$1 actual=0; shift
  "$@" > "$scratch/stdout" 2> "$scratch/stderr" || actual=$?
  [ "$actual" = "$expected" ] || fail "expected exit $expected, got $actual: $(cat "$scratch/stderr")"
}
count_calls() { grep -c "^$1" "$STUB/calls" || true; }
checkpoint_field() { awk -F '\t' -v key="$1" '$1 == key { print substr($0, length(key) + 2) }' "${2:-$CHECKPOINT}"; }
quota() { printf 'five_hour %s %s\nseven_day 10 %s\n' "$1" "$2" "$future" > "$HOME/.claude/orchestrator-claude-limits"; }
worker() {
  printf '{"ok":true,"result":{"dispatchId":"ctx_old","liveness":"%s","terminal":"%s"}}\n' "$1" "$2" > "$STUB/worker.json"
}

future=$(( $(date +%s) + 7200 ))
caller="$scratch/caller folder"
mkdir -p "$caller/work tree"
caller_abs=$(cd "$caller" && (pwd -W 2>/dev/null || pwd))
printf '%s\n' 'Original specification.' > "$caller/original spec.md"
title=$'Title with \'quotes\', a literal $(echo injected), and a\nnewline'
original=(--keep-open --model opus --effort high --worktree 'path:work tree'
          --spec-file 'original spec.md' --agent claude --task-title "$title")

workspace() {
  owner="$scratch/$1 owner folder"
  mkdir -p "$owner"
  printf '%s\n' '{"level":"super","bot":"stub"}' > "$owner/.orchestrator.json"
  export CHECKPOINT="$owner/state/continuation/task_A7.tsv"
  queue="$owner/state/resume/claude.queue"
  rm -f -- "$STUB"/*
  echo '{"ok":true,"result":{"dispatchId":"ctx_replacement","terminal":"term_new"}}' > "$STUB/start.json"
  echo '{"ok":true,"result":{"messageId":"msg_1"}}' > "$STUB/send.json"
  worker live term_current
  quota 99 "$future"
}
hit() (
  cd "$caller"
  bash "$scripts/continuation.sh" hit "$owner" --task task_A7 --dispatch ctx_old --terminal term_saved \
    --agent claude --step 'step 2' --done 'the parser' --next 'Run the focused test' "$@"
)
wake() { bash "$scripts/continuation.sh" wake "$owner" task_A7; }
queued_hit() {
  hit -- "${original[@]}" > /dev/null
  [ -s "$queue" ] || fail 'hit did not queue a wake'
  quota 20 "$future"
}

workspace usage
expect_exit 2 hit
expect_exit 2 hit --
[ ! -e "$CHECKPOINT" ] || fail 'invalid hit created a checkpoint'
! grep -q Sigue "$scripts/continuation.sh" || fail 'obsolete wake message remains'

# T16: a nonzero, timed-out, malformed, or incomplete worker read leaves the queued wake intact.
workspace read-failure
queued_hit
queued=$(cat "$queue")
SHOW_EXIT=1 expect_exit 1 wake
SHOW_EXIT=124 expect_exit 1 wake
printf '%s\n' '{"ok":true,"result":{"liveness":"exited"}' > "$STUB/worker.json"
expect_exit 1 wake
printf '%s\n' '{"ok":true,"result":{}}' > "$STUB/worker.json"
expect_exit 1 wake
[ "$(count_calls 'orchestration worker-start')" = 0 ] || fail 'started after an unreadable worker-show'
[ "$(cat "$queue")" = "$queued" ] && [ "$(checkpoint_field status)" = paused ] || fail 'lost the wake after a failed read'

# Quota checks run before worker-show, and a passed reset does not rearm the wake.
workspace quota
queued_hit
quota 99 "$future"
ORCHESTRATOR_RESUME_QUOTA="$scratch/handback" expect_exit 3 wake
[ -s "$scratch/handback" ] && [ "$(count_calls 'orchestration worker-show')" = 0 ] || fail 'quota did not rearm before reading the worker'
quota 99 "$(( $(date +%s) - 1 ))"
expect_exit 0 wake
[ "$(count_calls 'orchestration send')" = 1 ] || fail 'a passed reset blocked the live wake'

# T17 and T25: reclaim a dead lock, then address the live terminal with the saved next step.
workspace dead-lock
queued_hit
lock="$owner/state/continuation/task_A7.lock"
mkdir "$lock"
printf 'pid=999999999\r\nhost=%s\r\nstart=then\r\ncmd=old wake\r\n' "$(hostname | tr -d '\r\n')" > "$lock/owner"
expect_exit 0 wake
[ ! -e "$lock" ] && [ ! -s "$queue" ] || fail 'reclaimed wake did not clear its lock and queue entry'
grep -Fq 'orchestration send --to term_current --type status --subject \[task_A7\]\ continue --body-file ' "$STUB/calls" || fail 'wake did not address the live terminal'
! grep -q 'send --to dispatch:' "$STUB/calls" || fail 'wake addressed a dispatch'
grep -Fxq 'Continue where you left off. Next: Run the focused test.' "$STUB/body" || fail 'wrong message body'
[ "$(count_calls 'orchestration worker-start')" = 0 ] || fail 'started alongside a live worker'

# T20: follow-up delivery and explicit failure both leave the original wake queued.
workspace send-failure
queued_hit
echo '{"ok":true,"result":{"delivery":"follow_up"}}' > "$STUB/send.json"
expect_exit 1 wake
grep -Fq 'delivery: follow_up' "$scratch/stderr" || fail 'no follow-up diagnostic'
[ -s "$queue" ] || fail 'follow-up lost the wake'
echo '{"ok":false,"result":{"delivery":"relayed"}}' > "$STUB/send.json"
expect_exit 1 wake
grep -Fq 'ok: true' "$scratch/stderr" || fail 'no rejection diagnostic'
[ -s "$queue" ] && [ "$(checkpoint_field status)" = paused ] || fail 'send failure lost or settled the wake'
[ "$(count_calls 'orchestration worker-start')" = 0 ] || fail 'send failure started a worker'

# T18 and T19: overlap two wakes while the first is starting, then replay once more.
workspace overlapping-starts
queued_hit
worker exited term_saved
saved=("${original[@]}")
saved[6]="path:$caller_abs/work tree"
saved[8]="$caller_abs/original spec.md"
printf -v expected '%q ' "${saved[@]}"
[ "$(checkpoint_field argv)" = "${expected% }" ] || fail 'checkpoint did not save the original quoted arguments'
HOLD_START=1 wake > "$scratch/first" 2>&1 & first=$!
deadline=$(( SECONDS + 120 ))
until [ -f "$STUB/start-ready" ]; do
  kill -0 "$first" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ] || fail "worker-start did not arrive: $(cat "$scratch/first")"
  sleep .05
done
wake > "$scratch/second" 2>&1 & second=$!
wait "$second" || { : > "$STUB/release-start"; fail "second wake failed: $(cat "$scratch/second")"; }
: > "$STUB/release-start"
wait "$first" || fail "first wake failed: $(cat "$scratch/first")"
grep -Fq 'another wake holds' "$scratch/second" || fail 'overlapping wake did not respect the lock'
expect_exit 0 wake
[ "$(count_calls 'orchestration worker-start')" = 1 ] || fail 'wakes started more than one replacement'
[ "$(checkpoint_field status "$STUB/checkpoint-at-start")" = paused ] || fail 'checkpoint left paused before Orca accepted the start'
[ -z "$(checkpoint_field resuming_at "$STUB/checkpoint-at-start")" ] &&
  [ -n "$(checkpoint_field launch_pending_at "$STUB/checkpoint-at-start")" ] || fail 'pending start was recorded as accepted'
[ "$(checkpoint_field dispatch)" = ctx_replacement ] && [ "$(checkpoint_field status)" = resumed ] || fail 'receipt not recorded'
[ -n "$(checkpoint_field resuming_at)" ] && [ -z "$(checkpoint_field launch_pending_at)" ] || fail 'accepted start time was not recorded'
spec="$owner/state/continuation/task_A7.resume-spec.md"
spec_abs=$(cd "$(dirname "$spec")" && (pwd -W 2>/dev/null || pwd))/$(basename "$spec")
saved[8]=$spec_abs
printf -v expected '%q ' orchestration worker-start "${saved[@]}" --json --environment local
[ "$(cat "$STUB/start-argv")" = "${expected% }" ] || fail "replacement argv differs: $(cat "$STUB/start-argv")"
grep -Fxq 'Original specification.' "$spec" && grep -Fxq -- '- next: Run the focused test' "$spec" || fail 'resumed spec lost the original or the checkpoint'
[ "$(cat "$caller/original spec.md")" = 'Original specification.' ] || fail 'original spec was overwritten'
[ ! -s "$queue" ] || fail 'successful wakes left the queue entry'

# A lost start receipt leaves a durable reconciliation marker and prevents a second start.
workspace unconfirmed-start
queued_hit
worker exited term_saved
echo '{"ok":true,"result":{}}' > "$STUB/start.json"
expect_exit 1 wake
expect_exit 1 wake
grep -Fq 'reconcile' "$scratch/stderr" || fail 'retry did not explain the uncertain start'
[ "$(count_calls 'orchestration worker-start')" = 1 ] && [ -s "$queue" ] || fail 'retried or dropped an uncertain start'

echo 'Continuation wake tests passed'
