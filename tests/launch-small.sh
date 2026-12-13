#!/usr/bin/env bash
# Run with bash tests/launch-small.sh. Small launch.sh cases: a start with no task, the folder
# argument, and the launch lock released before the session id lookup. Stub Orca only.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home with a space" STUB="$scratch/stub"
export PATH="$scratch/bin:$PATH"
unset ORCHESTRATOR_RESUME_QUOTA
ws="$scratch/small ws"
mkdir -p "$scratch/bin" "$TMPDIR" "$HOME/.claude" "$STUB" "$ws/state"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"
export LOCK="$ws/state/.launch.lock"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB/calls"
case "$1 $2" in
  'orchestration worker-start')
    printf '%s\n' "$@" > "$STUB/start-argv"
    if [[ " $* " == *" --terminal "* ]]; then
      shift 2
      while [ "$#" -gt 0 ]; do
        case "${1%%=*}" in
          --agent|--model|--effort|--worktree|--surface|--name|--repo|--base-branch|--display-name|--comment|--setup)
            echo '{"ok":false,"error":{"code":"agent_unconfigured"}}'; exit 1 ;;
          --spec|--task-title|--terminal|--environment) [[ "$1" == *=* ]] || shift ;;
        esac
        shift
      done
    fi
    echo '{"ok":true,"result":{"dispatchId":"ctx_small"}}' ;;
  'agent launch')
    echo '{"ok":true,"result":{"outcome":{"kind":"terminal","handle":"term_s","paneKey":"tab:leaf"},"operationId":"op_s"}}' ;;
  'agent list')
    if [ "$3" = --environment ]; then echo '{"ok":true,"result":{"agents":[]}}'; exit 0; fi
    if [ -e "$LOCK" ]; then echo held >> "$STUB/lock-during-list"; fi
    echo '{"ok":true,"result":{"agents":[{"paneKey":"tab:leaf","orcaSessionId":"id_s"}]}}' ;;
  'terminal list') echo '{"ok":true,"result":{"terminals":[]}}' ;;
  'automations list') echo '{"ok":true,"result":{"automations":[]}}' ;;
  'automations create')
    echo '{"ok":true,"result":{"automation":{"id":"cccccccc-cccc-cccc-cccc-cccccccccccc"}}}' ;;
  'automations remove') printf '{"ok":true,"result":{"removed":true,"id":"%s"}}\n' "$3" ;;
  *) exit 99 ;;
esac
EOF
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$scratch/bin/sleep"
chmod +x "$scratch/bin/orca" "$scratch/bin/sleep"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# N-06: a worker-start with no task, while another task's start is queued, neither fails nor
# prints a drop message, and the queued line stays.
codex_queue="$ws/state/resume/codex.queue"
bash "$scripts/resume.sh" "$ws" --provider codex '2099-01-01T00:00:00Z' bash "$scripts/launch.sh" "$ws" \
  --agent codex --task-title T-5 --spec x > /dev/null
out=$(bash "$scripts/launch.sh" "$ws" --agent claude --spec 'no task' 2>&1) || fail "a start with no task failed: $out"
if grep -q 'dropped' <<< "$out"; then fail "a start with no task printed a drop: $out"; fi
grep -q -- 'T-5' "$codex_queue" || fail "a start with no task dropped another task's line"

# S-15: "." and a relative folder resolve with cd; a missing folder fails clearly.
: > "$STUB/calls"
out=$(cd "$ws" && bash "$scripts/launch.sh" . --agent claude --spec dot 2>&1) || fail "'.' was refused: $out"
grep -q '^orchestration worker-start' "$STUB/calls" || fail "'.' did not start"
out=$(cd "$scratch" && bash "$scripts/launch.sh" 'small ws' --agent claude --spec rel 2>&1) ||
  fail "a relative folder was refused: $out"
: > "$STUB/calls"
rc=0; out=$(bash "$scripts/launch.sh" "$scratch/missing" --agent claude --spec x 2>&1) || rc=$?
[ "$rc" = 2 ] && grep -Fxq "launch.sh: no such folder: $scratch/missing" <<< "$out" ||
  fail "a missing folder did not fail clearly (rc $rc): $out"
[ ! -s "$STUB/calls" ] || fail "a missing folder called Orca: $(cat "$STUB/calls")"

# A kept worker gets the task in its own terminal with no new-agent or creation options.
out=$(bash "$scripts/launch.sh" "$ws" --provider claude --spec '--agent=literal' --agent claude \
  --model=retired --effort high --worktree current --surface terminal --terminal term_kept \
  --name fix --repo=id:repo --base-branch main --display-name 'Fix round' --comment fix --setup skip 2>&1) ||
  fail "a kept-terminal start failed: $out"
expected=$(printf '%s\n' orchestration worker-start --spec '--agent=literal' --terminal term_kept --json --environment local)
[ "$(cat "$STUB/start-argv")" = "$expected" ] || fail "unexpected kept-terminal arguments: $(cat "$STUB/start-argv")"

# N-15: an independent start releases state/.launch.lock before looking up the session id.
sub="$ws/subs/sub one"
mkdir -p "$sub"
printf 'independent spec\n' > "$ws/ind.md"
out=$(bash "$scripts/launch.sh" "$ws" --independent --agent claude --worktree "path:$sub" --spec-file "$ws/ind.md" 2>&1) ||
  fail "independent start failed: $out"
grep -Fxq 'session-id: id_s' <<< "$out" || fail "no session id: $out"
grep -q '^agent list' "$STUB/calls" || fail 'the session id was not looked up'
[ ! -e "$STUB/lock-during-list" ] || fail 'the launch lock was held during the session id lookup'
[ ! -e "$LOCK" ] || fail 'the launch lock stayed after the start'

echo 'Launch small tests passed'
