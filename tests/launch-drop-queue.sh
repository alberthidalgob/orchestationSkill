#!/usr/bin/env bash
# Run with bash tests/launch-drop-queue.sh. A start launched by hand leaves the resume queue,
# and the replay never starts a task that already has a live dispatch. Stub Orca only.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home with a space" ORCA_LOG="$scratch/orca.log"
export PATH="$scratch/bin:$PATH" LIVENESS=live
unset ORCHESTRATOR_RESUME_QUOTA
ws="$scratch/drop super"
queue="$ws/state/resume/claude.queue"
claude="$HOME/.claude/orchestrator-claude-limits"
mkdir -p "$scratch/bin" "$TMPDIR" "$ws" "$(dirname "$claude")"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ORCA_LOG"
case "$1 $2" in
  'orchestration worker-start') echo '{"ok":true,"result":{"dispatchId":"ctx_t1"}}' ;;
  'orchestration worker-show')
    printf '{"ok":true,"result":{"dispatchId":"%s","liveness":"%s"}}\n' "$4" "$LIVENESS" ;;
  'automations list') echo '{"ok":true,"result":{"automations":[]}}' ;;
  'automations create')
    echo '{"ok":true,"result":{"automation":{"id":"cccccccc-cccc-cccc-cccc-cccccccccccc"}}}' ;;
  'automations remove') printf '{"ok":true,"result":{"removed":true,"id":"%s"}}\n' "$3" ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
starts() { grep -c '^orchestration worker-start' "$ORCA_LOG" || true; }
launch() {
  out=$(bash "$scripts/launch.sh" "$ws" --agent claude --task-title "$1" --spec 'drop test' 2>&1) || return $?
}
now=$(date +%s)
refuse() { printf 'five_hour 99 %s\nseven_day 5 %s\n' "$((now + 3600))" "$((now + 86400))" > "$claude"; }
clear_limit() { printf 'five_hour 5 %s\nseven_day 5 %s\n' "$((now + 3600))" "$((now + 86400))" > "$claude"; }

# A refused T-1 is queued; another task's start stays queued when T-1 is launched by hand.
: > "$ORCA_LOG"
refuse
rc=0; launch T-1 || rc=$?
[ "$rc" = 3 ] && grep -q -- 'T-1' "$queue" || fail "T-1 was not queued: $out"
rc=0; launch T-2 || rc=$?
[ "$rc" = 3 ] || fail "T-2 was not refused: $out"
t1_line=$(grep -F -- 'T-1' "$queue")
clear_limit
launch T-1 || fail "launch by hand failed: $out"
grep -Fxq 'resume: dropped queued start for T-1' <<< "$out" || fail "missing drop notice: $out"
if grep -q -- 'T-1' "$queue"; then fail "T-1 stayed queued: $(cat "$queue")"; fi
grep -q -- 'T-2' "$queue" || fail 'the start of another task was dropped'
[ -f "$ws/state/launches/ctx_t1.argv" ] || fail 'the start by hand was not recorded'

# Replay with T-1 already live: no second start, and the line leaves the queue.
printf '%s\n' "$t1_line" > "$queue"
: > "$ORCA_LOG"
out=$(bash "$scripts/resume.sh" "$ws" --run claude 2>&1) || fail "replay failed: $out"
[ "$(starts)" = 0 ] || fail "a live task was started again: $(cat "$ORCA_LOG")"
grep -Fxq 'skipped: T-1 has a live dispatch ctx_t1' <<< "$out" || fail "missing skip notice: $out"
[ ! -s "$queue" ] || fail "the skipped start stayed queued: $(cat "$queue")"

# A dispatch that is no longer live does not block the replay.
printf '%s\n' "$t1_line" > "$queue"
: > "$ORCA_LOG"
LIVENESS=unverifiable out=$(bash "$scripts/resume.sh" "$ws" --run claude 2>&1) || fail "replay failed: $out"
[ "$(starts)" = 1 ] || fail "an ended dispatch blocked the replay: $out"

echo 'Launch drop queue tests passed'
