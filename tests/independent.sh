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
    if [ "$3" = --environment ]; then
      case "${PREFLIGHT_MODE:-}" in
        agent) echo '{"ok":true,"result":{"agents":[{"orcaSessionId":"id_paneless","state":"done"}]}}' ;;
        truncated) echo '{"ok":true,"result":{"agents":[],"truncated":true}}' ;;
        *) echo '{"ok":true,"result":{"agents":[]}}' ;;
      esac
      exit 0
    fi
    case "${LIST_MODE:-}" in
      unavailable) echo '{"ok":true,"result":{"agents":[],"truncated":true}}'; exit 0 ;;
      empty) echo '{"ok":true,"result":{"agents":[]}}'; exit 0 ;;
      missing-once)
        if [ ! -e "$STUB/first-miss" ]; then
          : > "$STUB/first-miss"
          echo '{"ok":true,"result":{"agents":[]}}'
          exit 0
        fi ;;
      pane-only) echo '{"ok":true,"result":{"agents":[{"paneKey":"tab:leaf"}]}}'; exit 0 ;;
    esac
    count=$(( $(cat "$STUB/polls" 2>/dev/null || echo 0) + 1 ))
    echo "$count" > "$STUB/polls"
    if [ "$count" -gt "${LIST_DELAY:-0}" ] && [ "${LIST_MODE:-}" != pending ]; then
      row=',{"paneKey":"tab:leaf","orcaSessionId":"id_sub","kind":"terminal","state":"done"}'
    else row=''; fi
    printf '{"ok":true,"result":{"agents":[{"orcaSessionId":"id_other","paneKey":"tab:other"}%s]}}\n' "$row" ;;
  'orchestration send')
    if [ "${SEND_MODE:-}" = refused ]; then
      echo '{"ok":false,"error":{"code":"unknown_recipient"}}'
      exit 1
    fi
    if [ "${SEND_MODE:-}" = terminal-only ] && [[ "$(arg --to "$@")" == orca_session_id:* ]]; then
      echo '{"ok":false,"error":{"code":"session_caller_terminal_agent","message":"Messaging terminal agents by ID isn\u0027t supported yet; address its terminal instead. No message was sent."}}'
      exit 1
    fi
    cat -- "$(arg --body-file "$@")" > "$STUB/mail"
    echo '{"ok":true,"result":{"messageId":"msg_1","delivery":"relayed"}}' ;;
  'orchestration worker-show')
    echo '{"ok":true,"result":{"dispatchId":"ctx_legacy","terminal":"term_legacy","liveness":"live"}}' ;;
  'terminal list')
    if [ "${3:-}" = --worktree ] && [ "${REPLACE_LOCK_TEST:-}" = live ]; then
      echo '{"ok":true,"result":{"terminals":[{"handle":"term_old","state":"running"}]}}'
      exit 0
    elif [ "${3:-}" = --worktree ] && [ "${REPLACE_LOCK_TEST:-}" = dead ]; then
      echo '{"ok":true,"result":{"terminals":[]}}'
      exit 0
    fi
    if [ "${3:-}" = --environment ] && [ "${5:-}" = --worktree ]; then
      case "${PREFLIGHT_MODE:-}" in
        terminal) echo '{"ok":true,"result":{"terminals":[{"handle":"term_idle","state":"idle"}]}}' ;;
        exited) echo '{"ok":true,"result":{"terminals":[{"handle":"term_gone","state":"exited"}]}}' ;;
        unavailable) exit 7 ;;
        *) echo '{"ok":true,"result":{"terminals":[]}}' ;;
      esac
      exit 0
    fi
    case "${TERMINALS_MODE:-}" in
      empty) echo '{"ok":true,"result":{"terminals":[]}}'; exit 0 ;;
      exited) echo '{"ok":true,"result":{"terminals":[{"handle":"term_gone","state":"exited"}]}}'; exit 0 ;;
      truncated) echo '{"ok":true,"result":{"terminals":[],"truncated":true}}'; exit 0 ;;
      new-handle) echo '{"ok":true,"result":{"terminals":[{"handle":"term_reopened","tabId":"tab","leafId":"leaf"}]}}'; exit 0 ;;
    esac
    echo '{"ok":true,"result":{"terminals":[{"handle":"term_wrong","tabId":"tab","leafId":"other"},{"handle":"term_sub","tabId":"tab","leafId":"leaf"},{"handle":"term_legacy"}]}}' ;;
  'automations create')
    echo '{"ok":true,"result":{"automation":{"id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"}}}' ;;
  'automations list')
    echo '{"ok":true,"result":{"automations":[],"items":[],"orphanCount":0}}' ;;
  'automations remove')
    echo '{"ok":true,"result":{"removed":true}}' ;;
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
launch() {
  local -a options=()
  if [ "${1:-}" = --replace-dead ]; then options+=("$1"); shift; fi
  bash "$scripts/launch.sh" "$ws" --independent "${options[@]}" --agent claude --worktree "path:$sub" "$@"
}
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
calls() { grep -c -F -- "$1" "$STUB/calls" || true; }

out=$(LIST_DELAY=1 launch --spec-file "$spec" --model example --effort high)
grep -Fxq 'session: term=term_sub pane=tab:leaf op=op_sub' <<< "$out" || fail 'missing terminal receipt'
grep -Fxq 'session-id: id_sub' <<< "$out" || fail 'session was not matched by paneKey'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls "agent list --json --worktree path:$sub")" = 2 ] || fail 'expected one launch and two scoped polls'
tr -d '\r' < "$spec" | cmp - "$STUB/prompt" || fail 'spec text changed'
grep -Fq -- '--model example --effort high' "$STUB/calls" || fail 'model or effort missing'
for kind in agent terminal; do
  grep -Fxq "$kind list --environment local --worktree path:$sub --json" "$STUB/calls" ||
    fail "$kind inventory was not scoped to the sub folder and local host"
done

for mode in agent terminal truncated unavailable; do
  : > "$STUB/calls"
  if out=$(PREFLIGHT_MODE=$mode launch --prompt 'duplicate sub' 2>&1); then fail "launched with $mode inventory"; fi
  [ "$(calls 'agent launch')" = 0 ] || fail "a refused start reached Orca"
  case "$mode" in
    agent|terminal) grep -Fq "still lists an existing $mode session" <<< "$out" || fail "missing occupied-folder error" ;;
    *) grep -Fq 'could not verify' <<< "$out" || fail "missing inventory error" ;;
  esac
done
: > "$STUB/calls"
out=$(PREFLIGHT_MODE=exited launch --prompt 'exited terminal only')
grep -Fxq 'session-id: id_sub' <<< "$out" && [ "$(calls 'agent launch')" = 1 ] ||
  fail 'an exited terminal blocked an independent start'

: > "$STUB/calls"
out=$(PREFLIGHT_MODE=agent launch --replace-dead --prompt 'confirmed dead')
grep -Fxq 'session-id: id_sub' <<< "$out" && [ "$(calls 'agent launch')" = 1 ] || fail '--replace-dead did not allow one launch'

: > "$STUB/calls"
printf '%s\r\n' '- Identity: term_old' '- Kind: terminal' > "$sub/state/lock.md"
if REPLACE_LOCK_TEST=live launch --replace-dead --prompt 'live lock' > /dev/null 2>&1; then
  fail 'a live lock holder was replaced'
fi
[ -f "$sub/state/lock.md" ] && [ "$(calls 'agent launch')" = 0 ] || fail 'live lock was released or launch attempted'
out=$(REPLACE_LOCK_TEST=dead launch --replace-dead --prompt 'dead lock')
grep -Fq 'Released the dead session lock for term_old' <<< "$out" &&
  [ ! -e "$sub/state/lock.md" ] && [ "$(calls 'agent launch')" = 1 ] || fail 'dead lock was not released'

: > "$STUB/calls"
out=$(LIST_MODE=pending launch --prompt 'still starting')
grep -Fxq "session-id: pending (orca agent list --worktree path:$sub)" <<< "$out" || fail 'missing pending ID'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'agent list --json')" = 5 ] || fail 'pending launched again or did not poll'

: > "$STUB/calls"
out=$(launch --prompt local-only --environment local)
grep -Fq -- "--environment local" "$STUB/calls" || fail 'explicit local environment was not passed'
rc=0
out=$(launch --prompt x --environment remote-x 2>&1) || rc=$?
[ "$rc" = 2 ] || fail 'a remote environment was accepted'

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
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'agent list --json')" = 0 ] || fail 'lost reply retried or queried'

: > "$STUB/calls"
out=$(LAUNCH_MODE=unknown launch --prompt 'same task' --model stale --effort high)
grep -Fxq 'session-id: id_sub' <<< "$out" || fail 'unknown model did not fall back'
[ "$(calls 'agent launch')" = 2 ] && [ "$(calls '--model stale --effort high')" = 1 ] || fail 'default retry kept model or effort'
printf 'same task' | cmp - "$STUB/prompt" || fail 'retry changed the prompt'

queue="$ws/state/resume/claude.queue"
limits="$HOME/.claude/orchestrator-claude-limits"
refuse() { printf 'five_hour 98 %s\n' "$(( $(date +%s) + 3600 ))" > "$limits"; }
reset_limits() { printf 'five_hour 20 %s\n' "$(( $(date +%s) + 18000 ))" > "$limits"; }
replay() { bash "$scripts/resume.sh" "$ws" --run claude; }

: > "$STUB/calls"
refuse
if out=$(PREFLIGHT_MODE=agent launch --prompt 'occupied under quota' 2>&1); then fail 'occupied folder launched under quota'; fi
grep -Fq 'still lists an existing agent session' <<< "$out" && [ ! -e "$queue" ] ||
  fail 'occupied folder queued a launch under quota'
rc=0
out=$(cd "$ws" && launch --spec-file "$(basename "$spec")") || rc=$?
[ "$rc" = 3 ] && grep -q '^resume-at: ' <<< "$out" || fail 'refusal did not queue a wake'
grep -Fq -- '--independent' "$queue" && [ "$(calls 'agent launch')" = 0 ] || fail 'queue lost independent mode'
reset_limits
out=$(replay)
grep -Fxq 'session-id: id_sub' <<< "$out" || fail 'queued independent start did not replay'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'worker-start')" = 0 ] && [ ! -s "$queue" ] || fail 'replay used a worker or kept a completed job'
tr -d '\r' < "$spec" | cmp - "$STUB/prompt" || fail 'replay lost the relative spec path'

refuse
rc=0
launch --prompt 'queued lost reply' >/dev/null || rc=$?
[ "$rc" = 3 ] || fail 'expected second quota refusal'
reset_limits
out=$(LAUNCH_MODE=lost replay)
grep -Fq -- '--retry-launch op_lost' "$ws/state/resume/claude.reconcile" || fail 'queue lost the retry command'
[ ! -s "$queue" ] && grep -Fq '1 reconcile' <<< "$out" || fail 'uncertain independent launch stayed ready to replay'

hit() {
  local task=$1 session=$2
  shift 2
  local -a location=()
  [ -z "${TERMINAL:-}" ] || location+=(--terminal "$TERMINAL")
  [ -z "${PANE:-}" ] || location+=(--pane "$PANE")
  bash "$scripts/continuation.sh" hit "$ws" --task "$task" --session "$session" --agent claude "${location[@]}" \
    --step parser --done tests --next 'mail the checkpoint' -- \
    --independent --agent claude --worktree "path:$sub" "$@"
}
wake() { bash "$scripts/continuation.sh" wake "$ws" "$1"; }
checkpoint() { printf '%s/state/continuation/%s.tsv' "$ws" "$1"; }
checkpoint_field() { awk -F '\t' -v key="$2" '$1 == key { print substr($0, length(key) + 2) }' "$(checkpoint "$1")"; }

: > "$STUB/calls"
refuse
hit live orca_session_id:id_sub --spec-file "$spec" >/dev/null
reset_limits
out=$(replay)
grep -Fq 'resumed by mail' <<< "$out" && [ ! -s "$queue" ] || fail 'existing session checkpoint remained queued'
grep -Fq 'orchestration send --to orca_session_id:id_sub --type status --subject [live] continue --body-file' "$STUB/calls" || fail 'checkpoint was not mailed by session ID'
grep -Fq -- '- next: mail the checkpoint' "$STUB/mail" || fail 'mail did not include the continuation spec'
[ "$(calls 'agent launch')" = 0 ] && [ "$(calls 'worker-show')" = 0 ] || fail 'live session followed the wrong path'

: > "$STUB/calls"
hit terminal-only id_sub --spec-file "$spec" >/dev/null
out=$(SEND_MODE=terminal-only wake terminal-only)
grep -Fq 'resumed by mail' <<< "$out" || fail 'terminal-only Orca did not resume the existing pane'
grep -Fq 'orchestration send --to orca_session_id:id_sub --type status' "$STUB/calls" || fail 'terminal fallback skipped ID delivery'
grep -Fq 'orchestration send --to term_sub --type status' "$STUB/calls" || fail 'terminal fallback did not select the matching pane'
[ "$(calls 'agent launch')" = 0 ] && [ "$(calls 'orchestration send')" = 2 ] || fail 'terminal fallback launched or sent extra mail'
grep -Fq -- '- next: mail the checkpoint' "$STUB/mail" || fail 'terminal fallback lost the checkpoint'

: > "$STUB/calls"
TERMINAL=term_sub hit unlisted-terminal id_sub --spec-file "$spec" >/dev/null
out=$(LIST_MODE=empty wake unlisted-terminal)
grep -Fq 'resumed by mail' <<< "$out" || fail 'unlisted session with a live terminal did not resume'
[ "$(calls 'orchestration send --to term_sub --type status')" = 1 ] && [ "$(calls 'agent launch')" = 0 ] || fail 'an unlisted live terminal caused a replacement'
grep -Fq -- '- next: mail the checkpoint' "$STUB/mail" || fail 'unlisted terminal did not get the checkpoint'

: > "$STUB/calls"
TERMINAL=term_sub PANE=tab:leaf hit reopened id_sub --spec-file "$spec" >/dev/null
LIST_MODE=empty TERMINALS_MODE=new-handle wake reopened >/dev/null
[ "$(calls 'orchestration send --to term_reopened --type status')" = 1 ] && [ "$(calls 'agent launch')" = 0 ] || fail 'recorded pane did not locate its reopened terminal'

for mode in empty exited; do
  : > "$STUB/calls"
  task="terminal-$mode"
  TERMINAL=term_gone hit "$task" id_gone --spec-file "$spec" >/dev/null
  out=$(TERMINALS_MODE=$mode PREFLIGHT_MODE=$mode wake "$task")
  grep -Fq 'new independent session' <<< "$out" || fail "confirmed $mode terminal did not resume"
  [ "$(calls 'terminal list')" = 1 ] && [ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'orchestration send')" = 0 ] ||
    fail "confirmed $mode terminal did not cause one replacement with --replace-dead"
  [ "$(checkpoint_field "$task" session)" = id_sub ] || fail "replacement session ID was not recorded for $mode terminal"
done

: > "$STUB/calls"
hit transient id_sub --spec-file "$spec" >/dev/null
LIST_MODE=missing-once wake transient >/dev/null
[ "$(calls 'agent list')" = 3 ] && [ "$(calls 'orchestration send --to orca_session_id:id_sub')" = 1 ] && [ "$(calls 'agent launch')" = 0 ] || fail 'a single complete miss caused a replacement' # Two checks before the send, one after.

: > "$STUB/calls"
hit gone id_gone --prompt 'original inline spec' >/dev/null
out=$(wake gone)
grep -Fq 'new independent session' <<< "$out" || fail 'missing session was not replaced'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'orchestration send')" = 0 ] && [ "$(calls 'worker-start')" = 0 ] || fail 'replacement routed incorrectly'
[ "$(calls 'agent list --json')" = 3 ] || fail 'untracked terminal was replaced without two complete misses and a launch lookup'
grep -Fq $'previous_session\tid_gone' "$(checkpoint gone)" && grep -Fxq $'session\tid_sub' "$(checkpoint gone)" || fail 'replacement ID was not saved'
grep -Fxq 'original inline spec' "$STUB/prompt" && grep -Fq -- '- next: mail the checkpoint' "$STUB/prompt" || fail 'replacement prompt lost the original or continuation'

: > "$STUB/calls"
refuse
hit delayed id_gone --spec-file "$spec" >/dev/null
reset_limits
rc=0
out=$(LIST_MODE=empty replay) || rc=$?
[ "$rc" = 3 ] && [ -s "$queue" ] || fail 'delayed replacement did not keep its wake queued'
[ -z "$(checkpoint_field delayed session)" ] && [ "$(checkpoint_field delayed status)" = awaiting_session ] || fail 'delayed replacement stored a session ID or settled early'
[ "$(checkpoint_field delayed terminal)" = term_sub ] && [ "$(checkpoint_field delayed pane)" = tab:leaf ] &&
  [ "$(checkpoint_field delayed operation)" = op_sub ] || fail 'delayed replacement lost its launch receipt'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'orchestration send')" = 0 ] || fail 'first wake repeated the launch or sent mail'

if LIST_MODE=empty hit delayed id_gone --spec-file "$spec" > "$STUB/error" 2>&1; then fail 'hit overwrote the unresolved pane'; fi
LIST_MODE=empty TERMINALS_MODE=new-handle wake delayed >/dev/null
LIST_MODE=empty TERMINALS_MODE=truncated wake delayed >/dev/null
LIST_MODE=pane-only TERMINALS_MODE=empty wake delayed >/dev/null
[ "$(checkpoint_field delayed status)" = awaiting_session ] && [ "$(calls 'agent launch')" = 1 ] &&
  [ "$(calls 'orchestration send')" = 0 ] || fail 'wake acted while the replacement was listed or the inventory was incomplete'

out=$(wake delayed)
grep -Fq 'resumed by mail' <<< "$out" && [ ! -s "$queue" ] || fail 'wake did not settle the delayed replacement'
[ "$(checkpoint_field delayed session)" = id_sub ] && [ "$(checkpoint_field delayed status)" = resumed ] || fail 'wake did not save the reported ID'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'orchestration send --to orca_session_id:id_sub')" = 1 ] || fail 'wake did not mail the same replacement exactly once'
grep -Fq -- '- next: mail the checkpoint' "$STUB/mail" || fail 'delayed replacement mail lost the checkpoint'

: > "$STUB/calls"
hit lost-replacement id_gone --spec-file "$spec" >/dev/null
if LAUNCH_MODE=lost wake lost-replacement > "$STUB/error" 2>&1; then fail 'lost replacement was treated as confirmed'; fi
grep -Fq -- '--retry-launch op_lost' "$STUB/error" || fail 'lost replacement did not show the retry command'
if wake lost-replacement > "$STUB/error" 2>&1; then fail 'lost replacement was retried'; fi
grep -Fq -- '--retry-launch op_lost' "$STUB/error" || fail 'later wake lost the retry command'
[ "$(calls 'agent launch')" = 1 ] && [ "$(calls 'orchestration send')" = 0 ] || fail 'lost replacement caused another launch or send'

: > "$STUB/calls"
hit unavailable id_sub --spec-file "$spec" >/dev/null
if LIST_MODE=unavailable wake unavailable > "$STUB/error" 2>&1; then fail 'incomplete inventory accepted'; fi
grep -Fq 'could not verify independent session' "$STUB/error" || fail 'incomplete inventory gave no reason'
[ "$(calls 'agent launch')" = 0 ] && [ "$(calls 'orchestration send')" = 0 ] || fail 'incomplete inventory caused a start or send'

: > "$STUB/calls"
hit refused id_sub --spec-file "$spec" >/dev/null
if SEND_MODE=refused wake refused > "$STUB/error" 2>&1; then fail 'mail refusal accepted'; fi
grep -Fq 'was not confirmed' "$STUB/error" || fail 'mail refusal gave no reason'
if wake refused > "$STUB/error" 2>&1; then fail 'uncertain mail replayed'; fi
[ "$(calls 'agent launch')" = 0 ] && [ "$(calls 'orchestration send')" = 1 ] || fail 'mail refusal caused a retry or a new launch'

: > "$STUB/calls"
bash "$scripts/continuation.sh" hit "$ws" --task legacy --dispatch ctx_legacy --terminal term_legacy \
  --agent claude --step read --done tests --next 'resume the legacy sub' -- \
  --keep-open --agent claude --worktree "path:$sub" --spec-file "$spec" >/dev/null
out=$(wake legacy)
grep -Fq 'resumed in its own session' <<< "$out" || fail 'legacy sub failed to wake'
grep -Fq 'orchestration send --to term_legacy --type status' "$STUB/calls" || fail 'legacy dispatch did not use its terminal'
[ "$(calls 'agent list')" = 0 ] && [ "$(calls 'agent launch')" = 0 ] || fail 'legacy dispatch used independent mode'

echo 'independent session tests passed'
