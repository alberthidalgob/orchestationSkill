#!/usr/bin/env bash
# Only fixture data and stub terminals are used.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export PATH="$scratch/bin:$PATH" TMPDIR="$scratch/tmp" STUB="$scratch"
export CLAUDE_CONFIG_DIR="$scratch/claude"
mkdir -p "$scratch/bin" "$TMPDIR"
owner="$scratch/work space"
sub="$owner/sub with spaces"
mkdir -p "$sub/state"
git init -q "$owner"
git -C "$owner" config user.email tests@example.invalid
git -C "$owner" config user.name Tests
printf '{"level":"super"}\n' > "$owner/.orchestrator.json"
printf '{"level":"sub"}\n' > "$sub/.orchestrator.json"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$STUB/calls"
case "$1 $2" in
  'agent list') printf '{"ok":true,"result":{"agents":[{"paneKey":"tab:leaf","orcaSessionId":"sub_id"}]}}\n' ;;
  'agent launch') printf '{"ok":true,"result":{"operationId":"op_sub","outcome":{"handle":"term_old","paneKey":"tab:leaf"}}}\n' ;;
  'terminal list')
    if [ "${LIVE:-0}" = 1 ]; then
      printf '{"ok":true,"result":{"terminals":[{"handle":"term_old","state":"running"}]}}\n'
    else
      printf '{"ok":true,"result":{"terminals":[]}}\n'
    fi ;;
  'terminal create') printf '{"ok":true,"result":{"terminal":{"handle":"term_new"}}}\n' ;;
  'terminal send')
    until [ "$1" = --text ]; do shift; done
    bash -c "$2" > "$STUB/screen"
    printf '{"ok":true}\n' ;;
  'terminal read')
    grep -q '^\[orca resume exited\]' "$STUB/screen"
    if [ "${READ_MODE:-}" = fail ]; then
      printf '{"ok":true,"result":{"terminal":{"status":"running","tail":["[orca resume exited]"]}}}\n'
    else
      printf '{"ok":true,"result":{"terminal":{"status":"running","tail":["%s"]}}}\n' "$(head -1 "$STUB/screen")"
    fi ;;
  'terminal close') printf '{"ok":true}\n' ;;
  *) exit 99 ;;
esac
EOF
cat > "$scratch/bin/node" <<'EOF'
#!/usr/bin/env bash
[ "${2##*/}" = conversation.js ] && [ "$5" = term_old ] || exit 99
[ "${NO_ID:-0}" = 1 ] || printf '%s-id\r\n' "$3"
EOF
for pair in 'codex:OpenAI Codex' 'claude:Claude Code' 'agy:Antigravity'; do
  cat > "$scratch/bin/${pair%%:*}" <<EOF
#!/usr/bin/env bash
printf '%s\n' '$pair' "\$*" >> "\$STUB/provider"
printf '%s\n' '${pair#*:}'
EOF
done
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$scratch/bin/sleep"
chmod +x "$scratch/bin/"*

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
launch() {
  bash "$scripts/launch.sh" "$owner" --independent --replace-dead --no-resume --agent "$1" \
    --worktree "path:$sub" --model example --prompt 'sub task'
}
revive() { bash "$scripts/revive.sh" "$owner" "$sub"; }
for agent in claude codex antigravity; do
  rm -f "$owner/state/sessions.md"
  launch "$agent" >/dev/null
  grep -Fq "conversation=$agent-id" "$owner/state/sessions.md" || fail "missing recorded $agent ID"
  printf '%s\r\n' '- Identity: orca_session_id:sub_id' '- Kind: agent session' > "$sub/state/lock.md"
  : > "$STUB/calls"
  if LIVE=1 revive > /dev/null 2>&1; then fail 'revived a live session'; fi
  [ -f "$sub/state/lock.md" ] && ! grep -Fq 'terminal create' "$STUB/calls" || fail 'live lock was released'
  printf '%s\n' '- Identity: term_other' '- Kind: terminal' > "$sub/state/lock.md"
  if revive > /dev/null 2>&1; then fail 'revived across another session lock'; fi
  [ -f "$sub/state/lock.md" ] || fail 'another lock was released'
  printf '%s\r\n' '- Identity: orca_session_id:sub_id' '- Kind: agent session' > "$sub/state/lock.md"
  out=$(revive) || fail "could not revive $agent"
  grep -Fq 'term_new' <<< "$out" && grep -Fq 'Released the dead session lock' <<< "$out" &&
    [ ! -e "$sub/state/lock.md" ] || fail 'dead lock was not released'
  grep -Fq 'terminal=term_new' "$owner/state/sessions.md" || fail "missing new terminal"
done
grep -Fxq -- '--dangerously-bypass-approvals-and-sandbox -c check_for_update_on_startup=false resume codex-id' "$STUB/provider" ||
  fail 'bad Codex command'
grep -Fxq -- '--dangerously-skip-permissions --resume claude-id' "$STUB/provider" || fail 'bad Claude command'
grep -Fxq -- '--dangerously-skip-permissions --model example --conversation antigravity-id' "$STUB/provider" ||
  fail 'bad Antigravity command'
if out=$(READ_MODE=fail revive 2>&1); then fail 'accepted a return to the shell'; fi
grep -Fq 'launch.sh --independent --replace-dead' <<< "$out" || fail 'missing relaunch hint'
grep -Fq 'terminal close --terminal term_new' "$STUB/calls" || fail 'failed terminal was left open'

rm -f "$owner/state/sessions.md"
NO_ID=1 launch claude >/dev/null
: > "$STUB/calls"
if out=$(revive 2>&1); then fail 'accepted missing conversation ID'; fi
grep -Fq 'no conversation ID' <<< "$out" && [ ! -s "$STUB/calls" ] || fail 'missing ID reached Orca'

native_sub=$(cd "$sub" && (pwd -W 2>/dev/null || pwd))
slug=$(printf '%s' "$native_sub" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$CLAUDE_CONFIG_DIR/projects/$slug"
printf '{"sessionId":"fixture-claude","timestamp":"%s","cwd":"%s"}\r\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$native_sub" > "$CLAUDE_CONFIG_DIR/projects/$slug/fixture-claude.jsonl"
id=$(NO_ID=1 bash "$scripts/conversation.sh" claude "$native_sub" term_old "$(date +%s | awk '{ print $1 - 5 }')")
[ "$id" = fixture-claude ] || fail 'Claude transcript lookup without Node'
echo 'revive tests passed'
