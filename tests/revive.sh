#!/usr/bin/env bash
# Only fixture data and stub terminals are used.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
real_node=$(command -v node || true)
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
  'agent list')
    if [ -f "$STUB/new-terminal" ] && [ "${SESSION_PENDING:-0}" = 0 ]; then
      printf '{"ok":true,"result":{"agents":[{"paneKey":"tab:leaf","orcaSessionId":"sub_id"},{"paneKey":"tab:new","orcaSessionId":"orca_session_id:resumed_id"}]}}\n'
    elif [ -n "${DEAD_PANE:-}" ]; then
      printf '{"ok":true,"result":{"agents":[{"paneKey":"%s","orcaSessionId":"orca_session_id:resumed_id","kind":"terminal","state":"done"}]}}\n' "$DEAD_PANE"
    else
      printf '{"ok":true,"result":{"agents":[{"paneKey":"tab:leaf","orcaSessionId":"sub_id"}]}}\n'
    fi ;;
  'agent launch') printf '{"ok":true,"result":{"operationId":"op_sub","outcome":{"handle":"term_old","paneKey":"tab:leaf"}}}\n' ;;
  'terminal list')
    if [ "${LIVE:-0}" = 1 ]; then
      printf '{"ok":true,"result":{"terminals":[{"handle":"term_old","state":"running"}]}}\n'
    elif [ -f "$STUB/new-terminal" ]; then
      printf '{"ok":true,"result":{"terminals":[{"handle":"term_new","tabId":"tab","leafId":"new","state":"running"}]}}\n'
    else
      printf '{"ok":true,"result":{"terminals":[]}}\n'
    fi ;;
  'terminal create')
    : > "$STUB/new-terminal"
    printf '0\n' > "$STUB/reads"
    printf '{"ok":true,"result":{"terminal":{"handle":"term_new"}}}\n' ;;
  'terminal send')
    until [ "$1" = --text ]; do shift; done
    bash -c "$2" > "$STUB/screen"
    printf '{"ok":true}\n' ;;
  'terminal read')
    grep -q '^\[orca resume exited\]' "$STUB/screen"
    reads=$(( $(cat "$STUB/reads") + 1 ))
    printf '%s\n' "$reads" > "$STUB/reads"
    case "${READ_MODE:-}" in
      fail) printf '{"ok":true,"result":{"terminal":{"status":"running","tail":["[orca resume exited]"]}}}\n' ;;
      fail-third)
        if [ "$reads" = 3 ]; then
          printf '{"ok":true,"result":{"terminal":{"status":"running","tail":["[orca resume exited]"]}}}\n'
        else
          printf '{"ok":true,"result":{"terminal":{"status":"running","tail":["Starting the provider"]}}}\n'
        fi ;;
      scroll) printf '{"ok":true,"result":{"terminal":{"status":"running","tail":["Earlier conversation and the input box"]}}}\n' ;;
      *) printf '{"ok":true,"result":{"terminal":{"status":"running","tail":["%s"]}}}\n' "$(head -1 "$STUB/screen")" ;;
    esac ;;
  'terminal close')
    rm -f "$STUB/new-terminal"
    printf '{"ok":true}\n' ;;
  'orchestration send') printf '{"ok":true,"result":{"messageId":"msg_stub"}}\n' ;;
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
  rm -f "$owner/state/sessions.md" "$STUB/new-terminal"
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
  grep -Fq '| orca_session_id:resumed_id |' "$owner/state/sessions.md" || fail 'handle was not rebound by pane'
  ! grep -Fq '| orca_session_id:sub_id |' "$owner/state/sessions.md" || fail 'old handle stayed in the record'
  [ "$(cat "$STUB/reads")" = 2 ] || fail 'two startup banner reads did not finish verification early'
done
grep -Fxq -- '--dangerously-bypass-approvals-and-sandbox -c check_for_update_on_startup=false resume codex-id' "$STUB/provider" ||
  fail 'bad Codex command'
grep -Fxq -- '--dangerously-skip-permissions --resume claude-id' "$STUB/provider" || fail 'bad Claude command'
grep -Fxq -- '--dangerously-skip-permissions --model example --conversation antigravity-id' "$STUB/provider" ||
  fail 'bad Antigravity command'
rm -f "$STUB/new-terminal"
if out=$(READ_MODE=fail revive 2>&1); then fail 'accepted a return to the shell'; fi
grep -Fq 'launch.sh --independent --replace-dead' <<< "$out" || fail 'missing relaunch hint'
grep -Fq 'terminal close --terminal term_new' "$STUB/calls" || fail 'failed terminal was left open'
cp "$owner/state/sessions.md" "$STUB/before-delayed-exit"
if out=$(READ_MODE=fail-third revive 2>&1); then fail 'accepted a delayed return to the shell'; fi
grep -Fq 'launch.sh --independent --replace-dead' <<< "$out" && [ "$(cat "$STUB/reads")" = 3 ] ||
  fail 'delayed exit did not reach the failure path'
[ ! -e "$STUB/new-terminal" ] && cmp -s "$owner/state/sessions.md" "$STUB/before-delayed-exit" ||
  fail 'delayed exit left the shell open or rebound the session'

rm -f "$owner/state/sessions.md"
NO_ID=1 launch claude >/dev/null
grep -Eq 'conversation=pending .* started=[0-9]+' "$owner/state/sessions.md" || fail 'pending row is missing its start epoch'
: > "$STUB/calls"
if out=$(NO_ID=1 revive 2>&1); then fail 'accepted missing conversation ID'; fi
grep -Fq 'no conversation ID' <<< "$out" && [ ! -s "$STUB/calls" ] || fail 'missing ID reached Orca'

native_sub=$(cd "$sub" && (pwd -W 2>/dev/null || pwd))
slug=$(printf '%s' "$native_sub" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')
mkdir -p "$CLAUDE_CONFIG_DIR/projects/$slug"
printf '{"sessionId":"fixture-claude","timestamp":"%s","cwd":"%s"}\r\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$native_sub" > "$CLAUDE_CONFIG_DIR/projects/$slug/fixture-claude.jsonl"
id=$(NO_ID=1 bash "$scripts/conversation.sh" claude "$native_sub" term_old "$(date +%s | awk '{ print $1 - 5 }')")
[ "$id" = fixture-claude ] || fail 'Claude transcript lookup without Node'
out=$(NO_ID=1 READ_MODE=scroll SESSION_PENDING=1 revive) || fail 'late conversation with scrolled banner did not revive'
grep -Fq 'Address term_new through orca.sh' <<< "$out" || fail 'no pending Orca ID guidance'
grep -Fq '| term_new |' "$owner/state/sessions.md" && grep -Fq 'pane=tab:new' "$owner/state/sessions.md" ||
  fail 'pending ID did not record the new terminal and pane'
grep -Fq 'conversation=fixture-claude' "$owner/state/sessions.md" || fail 'recovered conversation ID was not recorded'
grep -Fxq -- '--dangerously-skip-permissions --resume fixture-claude' "$STUB/provider" ||
  fail 'late conversation ID was not used for revival'
[ "$(cat "$STUB/reads")" = 5 ] || fail 'a bannerless revival skipped the full verification window'

cp "$owner/state/sessions.md" "$STUB/pending-session"
mail_pending() {
  bash "$scripts/orca.sh" "$owner" --whole orchestration send --to=term_new --type status --subject 'sub task'
}
SESSION_PENDING=1 mail_pending >/dev/null
cmp -s "$owner/state/sessions.md" "$STUB/pending-session" || fail 'an unreported session ID changed the pending row'
: > "$STUB/calls"
mail_pending >/dev/null
grep -Fq '| orca_session_id:resumed_id |' "$owner/state/sessions.md" || fail 'mail did not fill in the reported session ID'
grep -Fq 'orchestration send --to=term_new' "$STUB/calls" || fail 'mail did not use the requested terminal'

cp "$STUB/pending-session" "$owner/state/sessions.md"
rm -f "$STUB/new-terminal"
printf '%s\r\n' '- Identity: orca_session_id:resumed_id' '- Kind: agent session' > "$sub/state/lock.md"
: > "$STUB/calls"
if DEAD_PANE=tab:other revive >/dev/null 2>&1; then fail 'revived with a mismatched lock-owner pane'; fi
[ -f "$sub/state/lock.md" ] && ! grep -Fq 'terminal create' "$STUB/calls" ||
  fail 'mismatched lock-owner pane was treated as the recorded sub'
out=$(DEAD_PANE=tab:new revive) || fail 'could not revive again from a row with a pending session ID'
grep -Fq 'Released the dead session lock for orca_session_id:resumed_id' <<< "$out" &&
  [ ! -e "$sub/state/lock.md" ] || fail 'the lock for the recorded dead pane was left in place'

if [ -n "$real_node" ] && "$real_node" --no-warnings -e "require('node:sqlite')" 2>/dev/null; then
  mkdir -p "$scratch/appdata/orca"
  export APPDATA=$(cd "$scratch/appdata" && (pwd -W 2>/dev/null || pwd))
  export CLAUDE_CONFIG_DIR=$(cd "$CLAUDE_CONFIG_DIR" && (pwd -W 2>/dev/null || pwd))
  "$real_node" --no-warnings - "$native_sub" <<'JS'
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');
const db = new DatabaseSync(path.join(process.env.APPDATA, 'orca', 'orchestration.db'));
db.exec('CREATE TABLE worker_terminal_resources (terminal_handle TEXT PRIMARY KEY, resume_session TEXT)');
const put = db.prepare('INSERT INTO worker_terminal_resources VALUES (?, ?)');
const folder = process.argv[2];
const cwd = process.platform === 'win32' ? folder.replaceAll('/', '\\') : folder;
put.run('term_claude', JSON.stringify({
  agent: 'claude', connectionId: 'local',
  providerSession: { key: 'session_id', id: 'database-claude', cwd },
}));
put.run('term_agy', JSON.stringify({
  agent: 'antigravity', connectionId: 'local',
  providerSession: { key: 'conversation_id', id: 'database-agy' },
}));
db.close();
JS
  lookup() { "$real_node" --no-warnings "$scripts/conversation.js" "$@"; }
  [ "$(lookup claude "$native_sub" term_claude 0)" = database-claude ] || fail 'nested Claude cwd did not match'
  [ "$(lookup antigravity "$native_sub" term_agy 0)" = database-agy ] || fail 'Antigravity row without cwd did not match'
  [ -z "$(lookup claude "$native_sub/wrong" term_claude 0)" ] || fail 'matched wrong cwd'
  [ -z "$(lookup claude "$native_sub" term_agy 0)" ] || fail 'matched wrong agent with missing cwd'
  [ "$(lookup claude "$native_sub" term_missing "$(date +%s | awk '{ print $1 - 60 }')")" = fixture-claude ] ||
    fail 'real Node lookup did not fall back to the transcript'
else
  echo 'SQLite fixture skipped because Node with node:sqlite is unavailable.'
fi
echo 'revive tests passed'
