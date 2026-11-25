#!/usr/bin/env bash
# Run with bash tests/independent.sh. No live Orca calls.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home" STUB="$scratch/stub" PATH="$scratch/bin:$PATH"
mkdir -p "$TMPDIR" "$HOME/.claude" "$STUB" "$scratch/bin"
unset ORCHESTRATOR_RESUME_QUOTA

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$STUB/calls"
arg() {
  local flag=$1
  shift
  while [ "$#" -gt 1 ]; do
    if [ "$1" = "$flag" ]; then printf '%s' "$2"; return; fi
    shift
  done
  return 1
}
case "$1 $2" in
  'agent launch')
    if [ "${LAUNCH_MODE:-}" = lost ]; then
      echo '{"ok":false,"error":{"code":"launch_reply_lost","details":{"operationId":"op_lost"}}}'
      exit 1
    fi
    if [ "${LAUNCH_MODE:-}" = unknown ] && arg --model "$@" >/dev/null; then
      echo '{"ok":false,"error":{"code":"unknown_model"}}'
      exit 1
    fi
    while [ "$#" -gt 1 ] && [ "$1" != --prompt ]; do shift; done
    printf '%s' "$2" > "$STUB/prompt"
    echo '{"ok":true,"result":{"outcome":{"kind":"terminal","handle":"term_sub","paneKey":"tab:leaf"},"worktreeId":"folder_1","receipt":{"mode":"terminal","preferred":"terminal"},"prompt":{"delivery":"submit","outcome":"handed-to-terminal"},"placement":{"groupId":"group_1"},"operationId":"op_sub"}}' ;;
  'agent list')
    count=$(( $(cat "$STUB/polls" 2>/dev/null || echo 0) + 1 ))
    echo "$count" > "$STUB/polls"
    if [ "$count" -gt "${LIST_DELAY:-0}" ] && [ "${LIST_MODE:-}" != pending ]; then
      row=',{"paneKey":"tab:leaf","orcaSessionId":"id_sub","kind":"terminal","state":"done"}'
    else row=''; fi
    printf '{"ok":true,"result":{"agents":[{"orcaSessionId":"id_other","paneKey":"tab:other"}%s]}}\n' "$row" ;;
  *) exit 99 ;;
esac
EOF
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$scratch/bin/sleep"
chmod +x "$scratch/bin/orca" "$scratch/bin/sleep"

ws="$scratch/owner"
sub="$ws/subs/sub with spaces"
mkdir -p "$sub/state" "$ws/state"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"
spec="$ws/task with spaces.md"
printf 'a "quoted" line\r\n--keep-open is prompt text\r\n\r\n' > "$spec"
launch() { bash "$scripts/launch.sh" "$ws" --independent --agent claude --worktree "path:$sub" "$@"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
calls() { grep -c -F -- "$1" "$STUB/calls" || true; }

out=$(LIST_DELAY=1 launch --spec-file "$spec" --model example --effort high)
grep -Fxq 'session: term=term_sub pane=tab:leaf op=op_sub' <<< "$out" || fail 'missing terminal receipt'
grep -Fxq 'session-id: id_sub' <<< "$out" || fail 'session was not matched by paneKey'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls "agent list --json --worktree path:$sub")" = 2 ] || fail 'expected one launch and two scoped polls'
tr -d '\r' < "$spec" | cmp - "$STUB/prompt" || fail 'spec text changed'
grep -Fq -- '--model example --effort high' "$STUB/calls" || fail 'model or effort missing'

: > "$STUB/calls"
out=$(LIST_MODE=pending launch --prompt 'still starting')
grep -Fxq "session-id: pending (orca agent list --worktree path:$sub)" <<< "$out" || fail 'missing pending ID'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'agent list')" = 5 ] || fail 'pending launched again or did not poll'

: > "$STUB/calls"
for flag in --keep-open --terminal --run --task-title --parent --deps; do
  rc=0
  out=$(launch --prompt spec "$flag" 2>&1) || rc=$?
  [ "$rc" = 2 ] && grep -Fq -- "$flag is not supported with --independent" <<< "$out" || fail "accepted $flag"
done
[ ! -s "$STUB/calls" ] || fail 'invalid flags reached Orca'

rc=0
out=$(LAUNCH_MODE=lost launch --prompt /clear --model example) || rc=$?
[ "$rc" = 1 ] && grep -Fxq 'operationId: op_lost' <<< "$out" || fail 'missing lost launch ID'
grep -Fq -- 'Retry from the same directory and host: MSYS_NO_PATHCONV=1 orca agent launch' <<< "$out" || fail 'missing retry command'
grep -Fq -- '--prompt /clear' <<< "$out" || fail 'retry changed the prompt'
grep -Fq -- '--retry-launch op_lost' <<< "$out" || fail 'retry needs the original operation'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'agent list')" = 0 ] || fail 'lost reply retried or queried'

: > "$STUB/calls"
out=$(LAUNCH_MODE=unknown launch --prompt 'same task' --model stale --effort high)
grep -Fxq 'session-id: id_sub' <<< "$out" || fail 'unknown model did not fall back'
[ "$(calls 'agent launch')" = 2 ] && [ "$(calls '--model stale --effort high')" = 1 ] || fail 'default retry kept model or effort'
printf 'same task' | cmp - "$STUB/prompt" || fail 'retry changed the prompt'

echo 'independent session tests passed'
