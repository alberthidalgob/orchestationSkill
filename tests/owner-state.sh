#!/usr/bin/env bash
# Run with bash tests/owner-state.sh. All Orca calls use a stub.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home with a space"
export PATH="$scratch/bin:$PATH" ORCA_LOG="$scratch/orca.log" ORCA_START="$scratch/start.log"
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
unset ORCHESTRATOR_RESUME_QUOTA

ws="$scratch/super workspace"
owner="$ws/subs/x"
owner_state="$owner/state/resume"
super_state="$ws/state/resume"
caller="$scratch/start directory"
rollout="$HOME/.codex/sessions/2026/rollout-owner.jsonl"
mkdir -p "$scratch/bin" "$TMPDIR" "$ws" "$caller/rel/wt" "$(dirname "$rollout")"
printf '%s\n' '{"level":"super","bot":"stub","tiers":{"claude":{"standard":{"model":"test"}}}}' > "$ws/.orchestrator.json"
printf '%s\n' 'task spec' > "$caller/rel/spec.md"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$1 $2" >> "$ORCA_LOG"
case "$1 $2" in
  'automations create')
    printf '%s\n' "$@" >> "$ORCA_LOG"
    item='{"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","name":"orchestrator-resume x codex"}'
    printf '%s\n' "$item" > "$ORCA_LOG.active"
    printf '{"ok":true,"id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","result":{"automation":%s}}\n' "$item" ;;
  'automations list')
    item=
    if [ -f "$ORCA_LOG.active" ]; then item=$(cat "$ORCA_LOG.active"); fi
    printf '{"ok":true,"result":{"automations":[%s],"items":[],"orphanCount":0}}\n' "$item" ;;
  'automations remove')
    rm -f "$ORCA_LOG.active"
    printf '{"ok":true,"result":{"removed":true,"id":"%s"}}\n' "$3" ;;
  'orchestration worker-start')
    printf '%s\n' "$@" >> "$ORCA_START"
    echo '{"ok":true,"result":{"dispatchId":"ctx_stub"}}' ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect_exit() {
  local expected=$1 rc=0
  shift
  "$@" || rc=$?
  [ "$rc" = "$expected" ] || fail "expected exit $expected, got $rc: $*"
}
queued_command() {
  local line
  line=$(printf '%q ' "$@")
  printf '%s\n' "${line% }"
}

bash "$scripts/create-sub.sh" "$ws" x "$caller" --no-register --no-icon
printf '%s\n' views/ state/resume/ state/.launch.lock/ state/launches/ state/continuation/ 'state/.statusline.cache*' '*.stackdump' > "$scratch/expected-ignore"
cmp -s "$scratch/expected-ignore" "$owner/.gitignore" || fail 'wrong sub .gitignore'

# T9: read quota from the fixture home, but keep the queue, automation and cache in the sub.
# T10: run the saved command from another directory with the same paths in the Orca arguments.
printf '%s\n' '{"payload":{"rate_limits":{"primary":{"used_percent":99}}}}' > "$rollout"
(
  cd "$caller"
  expect_exit 3 bash "$scripts/launch.sh" "$owner" --agent codex --spec-file rel/spec.md --worktree path:rel/wt
  expect_exit 3 bash "$scripts/launch.sh" '../super workspace/subs/x' --agent=codex \
    --spec-file=rel/spec.md --worktree 'path:D:\other worktree'
)
[ ! -e "$ws/state" ] || fail 'queuing for a sub created state in the super'
[ ! -e "$owner/state/.launch.lock" ] && [ ! -e "$owner_state/.lock" ] || fail 'owner lock was left behind'
[ -s "$owner_state/codex.last" ] && [ "$(cat "$owner_state/codex.backoff")" = 2 ] || fail 'owner quota state missing'
grep -q '^bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb ' "$owner_state/codex.automation" || fail 'owner automation missing'
owner_native=$(cd "$owner" && (pwd -W 2>/dev/null || pwd))
grep -Fxq "path:$owner_native" "$ORCA_LOG" || fail 'automation was scheduled outside the owner'

caller_native=$(cd "$caller" && (pwd -W 2>/dev/null || pwd))
spec="$caller_native/rel/spec.md"
worktree="path:$caller_native/rel/wt"
{
  queued_command bash "$scripts/launch.sh" "$owner" --agent codex --spec-file "$spec" --worktree "$worktree"
  queued_command bash "$scripts/launch.sh" "$owner" --agent=codex \
    "--spec-file=$spec" --worktree 'path:D:/other worktree'
} > "$scratch/expected-queue"
cmp -s "$scratch/expected-queue" "$owner_state/codex.queue" || fail 'queue paths or FIFO order differ'
out=$(bash "$scripts/reload.sh" "$owner")
grep -Fq -- "$(queued_command bash "$scripts/resume.sh" "$owner" --run codex)" <<< "$out" || fail 'reload omitted the owner wake'

reset=$(( $(date +%s) + 3600 ))
printf '{"payload":{"rate_limits":{"primary":{"used_percent":10,"resets_at":%s}}}}\n' "$reset" > "$rollout"
(cd "$scratch" && bash "$scripts/resume.sh" "$owner" --run codex)
{
  printf '%s\n' orchestration worker-start --agent codex --spec-file "$spec" --worktree "$worktree" --json --environment local
  printf '%s\n' orchestration worker-start --agent=codex \
    "--spec-file=$spec" --worktree 'path:D:/other worktree' --json --environment local
} > "$scratch/expected-start"
cmp -s "$scratch/expected-start" "$ORCA_START" || fail 'replay changed the absolute paths'
[ ! -s "$owner_state/codex.queue" ] && [ ! -e "$owner_state/codex.automation" ] || fail 'replay did not settle'
[ ! -e "$ws/state" ] || fail 'replaying a sub queue created state in the super'

# T23: migrate mixed legacy entries from a sub call. Include both legacy provider naming
# forms, an already queued line, a missing owner and a wake whose script path has spaces.
migrator="$ws/subs/migrate"
mkdir -p "$ws/state" "$migrator"
printf '%s\n' '{"level":"sub"}' > "$migrator/.orchestrator.json"
super_line=$(queued_command bash "$scripts/launch.sh" "$ws" --spec super)
owner_line=$(queued_command bash "$scripts/launch.sh" "$owner" --spec owner)
next_line=$(queued_command bash "$scripts/launch.sh" "$owner" --spec 'owner later')
missing_line=$(queued_command bash "$scripts/launch.sh" "$ws/subs/missing" --spec gone)
unknown_line='bash ./launch.sh "$(touch should-not-run)" --spec unknown'
wake_line="bash \"$caller/continuation.sh\" wake \"$owner\" T-1"
old_automation='cccccccc-cccc-cccc-cccc-cccccccccccc 2099-01-02T00:00:00Z'
printf '%s\r\n' "$super_line" "$owner_line" "$unknown_line" "$missing_line" "$next_line" > "$ws/state/resume-queue.sh"
printf '%s\n' "$wake_line" > "$ws/state/resume-queue-codex.sh"
printf '%s\n' "legacy $owner_line" > "$ws/state/resume-queue-codex.sh.running"
printf '%s\n' "$old_automation" > "$ws/state/.resume-automation-codex"
printf '%s\n' "$owner_line" > "$owner_state/claude.queue"

: > "$ORCA_LOG"
for run in 1 2; do
  (cd "$scratch" && bash "$scripts/resume.sh" "$migrator" --provider antigravity --drop bash unrelated)
  printf '%s\n' "$super_line" "$unknown_line" "$missing_line" > "$scratch/expected-super"
  printf '%s\n' "$owner_line" "$next_line" > "$scratch/expected-owner"
  cmp -s "$scratch/expected-super" "$super_state/claude.queue" || fail "wrong super queue after migration $run"
  cmp -s "$scratch/expected-owner" "$owner_state/claude.queue" || fail "wrong sub queue after migration $run"
  [ "$(cat "$owner_state/codex.queue")" = "$wake_line" ] || fail 'migrated wake went to the wrong queue'
  [ "$(cat "$super_state/codex.queue.running")" = "legacy $owner_line" ] || fail 'legacy running file was lost'
  [ "$(cat "$super_state/codex.automation")" = "$old_automation" ] || fail 'old automation did not stay in the super'
  [ ! -e "$owner_state/codex.automation" ] || fail 'old automation was moved to the sub'
  [ ! -e "$owner_state/.lock" ] && [ ! -e "$super_state/.lock" ] &&
    [ ! -e "$migrator/state/resume/.lock" ] || fail 'migration left a lock'
  [ ! -e "$ws/state/resume-queue.sh" ] && [ ! -e "$ws/state/resume-queue-codex.sh" ] &&
    [ ! -e "$ws/state/resume-queue-codex.sh.running" ] && [ ! -e "$ws/state/.resume-automation-codex" ] ||
    fail 'migration left old state'
  [ ! -e "$scratch/should-not-run" ] && [ ! -s "$ORCA_LOG" ] || fail 'migration ran a command'
done

echo 'Owner state tests passed'
