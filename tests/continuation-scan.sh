#!/usr/bin/env bash
# Run with bash tests/continuation-scan.sh. launch.sh records, continuation.sh scan, wake's
# "unverifiable is never gone" rule, and that reload.sh only prints the scan command; a stubbed Orca, no network.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home" STUB="$scratch/stub"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin" "$TMPDIR" "$HOME/.codex" "$HOME/.claude" "$STUB"
unset ORCHESTRATOR_RESUME_QUOTA
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$scratch/bin/sleep"; chmod +x "$scratch/bin/sleep"

cat > "$scratch/bin/orca" <<'STUBEND'
#!/usr/bin/env bash
printf -v call '%q ' "$@"
printf '%s\n' "${call% }" >> "$STUB/calls"
case "$1 $2" in
  'orchestration worker-start')
    cat "$STUB/start.json"; exit "${START_EXIT:-0}" ;;
  'orchestration worker-show') [ ! -f "$STUB/show-fail" ] || exit 1; cat "$STUB/worker.json" ;;
  'orchestration task-list')
    echo '{"ok":true,"result":{"tasks":[{"id":"task_x","status":"'"$(cat "$STUB/task-status" 2>/dev/null || echo running)"'"}]}}' ;;
  'terminal list') cat "$STUB/terminals.json" ;;
  'terminal read') cat "$STUB/read.json" ;;
  'orchestration send') echo '{"ok":true,"result":{"messageId":"m"}}' ;;
  'automations list') echo '{"ok":true,"result":{"automations":[]}}' ;;
  'automations create') echo '{"ok":true,"result":{"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","automation":{"id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"}}}' ;;
  'automations remove') echo '{"ok":true,"result":{"removed":true}}' ;;
  *) exit 99 ;;
esac
STUBEND
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
calls() { grep -c "^$1" "$STUB/calls" 2>/dev/null || true; }
future=$(( $(date +%s) + 7200 ))
worker() { # dispatch liveness stage activity terminal state
  printf '{"ok":true,"result":{"dispatchId":"%s","runId":"run_1","taskId":"task_x","liveness":"%s","stage":"%s","activity":"%s","terminal":"%s","state":"%s"}}\n' "$@" > "$STUB/worker.json"
}
reset_stub() {
  rm -f -- "$STUB"/*; : > "$STUB/calls"
  echo '{"ok":true,"result":{"dispatchId":"ctx_new","taskId":"task_x","terminal":"term_new"}}' > "$STUB/start.json"
  echo '{"ok":true,"result":{"terminals":[{"handle":"term_old"}]}}' > "$STUB/terminals.json"
  echo '{"ok":true,"result":{"text":"working\nYou'"'"'ve hit your usage limit. Try again later."}}' > "$STUB/read.json"
  worker ctx_old live settled idle term_old running
}

owner="$scratch/owner folder"; mkdir -p "$owner/work tree"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$owner/.orchestrator.json"
printf 'Spec.\n' > "$owner/spec.md"
owner_abs=$(cd "$owner" && (pwd -W 2>/dev/null || pwd))
printf -v esc "%q" "$owner_abs"
reset_stub

# --- launch.sh records a start; the exit code is orca's
( cd "$owner" && bash "$scripts/launch.sh" "$owner" --no-resume --agent codex --model gpt-x --name 'My task' --spec-file spec.md --worktree 'path:work tree' --task-title T ) > "$scratch/out" 2> "$scratch/err" || fail "launch failed: $(cat "$scratch/err")"
rec="$owner/state/launches/ctx_new.argv"
[ -f "$rec" ] || fail "no launch record: $(cat "$scratch/out" "$scratch/err")"
grep -Fq -- "--spec-file $esc/spec.md" "$rec" && grep -Fq -- "path:$esc/work\ tree" "$rec" || fail "paths not absolute: $(cat "$rec")"
grep -Fxq $'agent\tcodex' "$rec" && grep -Fxq $'terminal\tterm_new' "$rec" && grep -Fxq $'name\tMy task' "$rec" || fail "record fields: $(cat "$rec")"
( cd "$scratch" && bash "$scripts/launch.sh" "$owner" --no-resume --agent codex --spec-file "$owner_abs/spec.md" --task-title T ) > /dev/null 2>&1 || fail 'launch with an absolute spec failed'
grep -Fq -- "--spec-file $esc/spec.md" "$rec" || fail "absolute spec path changed: $(cat "$rec")"
rc=0; ( cd "$owner" && START_EXIT=7 bash "$scripts/launch.sh" "$owner" --no-resume --agent codex --spec x ) > /dev/null 2>&1 || rc=$?
[ "$rc" = 7 ] || fail "exit code is not orca's: $rc"

# --- an answer with no dispatchId writes no record
rm -f "$owner/state/launches/"*
echo '{"ok":false,"error":{"code":"x"}}' > "$STUB/start.json"
( cd "$owner" && bash "$scripts/launch.sh" "$owner" --no-resume --agent codex --spec x ) > /dev/null 2>&1 || true
[ -z "$(ls "$owner/state/launches" 2>/dev/null)" ] || fail 'record written without a dispatchId'

mkrec() { # dispatch [name]
  mkdir -p "$owner/state/launches"
  printf 'argv\t%s\ndispatch\t%s\nterminal\t%s\nagent\t%s\nmodel\t\nname\t%s\nstarted\tnow\n' \
    "--agent codex --spec-file ${owner_abs// /\ }/spec.md" "$1" term_old codex "${2:-}" > "$owner/state/launches/$1.argv"
}
clean() { rm -rf "$owner/state/continuation" "$owner/state/resume" "$owner/state/launches"; }
mkdir -p "$HOME/.codex/sessions/2026"
echo "{\"payload\":{\"rate_limits\":{\"primary\":{\"used_percent\":97.5,\"resets_at\":$future}}}}" > "$HOME/.codex/sessions/2026/rollout-1.jsonl"

# --- T21: a record, no checkpoint, the limit message in the terminal
reset_stub; clean; mkrec ctx_old 'Task A'
bash "$scripts/continuation.sh" scan "$owner" > "$scratch/out" 2> "$scratch/err" || fail "scan failed: $(cat "$scratch/err" "$scratch/out")"
grep -Fq 'scan: ctx_old stopped on its usage limit: hit Task_A' "$scratch/out" || fail "no hit line: $(cat "$scratch/out")"
cp_file="$owner/state/continuation/Task_A.tsv"
[ -f "$cp_file" ] || fail 'no checkpoint'
grep -Fq $'dispatch\tctx_old' "$cp_file" && grep -Fq "spec-file ${owner_abs// /\ }/spec.md" "$cp_file" || fail "checkpoint: $(cat "$cp_file")"
[ -s "$owner/state/resume/codex.queue" ] || fail "wake not queued: $(cat "$scratch/out" "$scratch/err")"

# --- the limit message older than the last 40 lines: no hit (the checkpoint above is kept aside)
mv "$owner/state" "$scratch/state-kept"; mkrec ctx_old 'Task A'
old_text="You've hit your usage limit."; for i in $(seq 1 45); do old_text+="\\nline $i"; done
printf '{"ok":true,"result":{"text":"%s"}}\n' "$old_text" > "$STUB/read.json"
bash "$scripts/continuation.sh" scan "$owner" > /dev/null 2>&1 || fail 'scan failed (old text)'
[ ! -d "$owner/state/continuation" ] || fail 'matched a limit message older than 40 lines'
rm -rf "$owner/state"; mv "$scratch/state-kept" "$owner/state"

# --- a checkpoint already names the dispatch: no worker-show
: > "$STUB/calls"
bash "$scripts/continuation.sh" scan "$owner" > /dev/null 2>&1 || fail 'scan 2 failed'
[ "$(calls 'orchestration worker-show')" = 0 ] || fail 'read a worker that has a checkpoint'

# --- worker-show fails: the record stays, no hit
reset_stub; clean; mkrec ctx_old; : > "$STUB/show-fail"
bash "$scripts/continuation.sh" scan "$owner" > /dev/null 2> "$scratch/err" || fail 'scan failed on a failed read'
[ -f "$owner/state/launches/ctx_old.argv" ] && [ ! -d "$owner/state/continuation" ] || fail 'a failed read deleted the record or hit'
grep -Fq 'skipped' "$scratch/err" || fail 'no skip message'

# --- completed task: the record is deleted
reset_stub; clean; mkrec ctx_old; echo completed > "$STUB/task-status"
bash "$scripts/continuation.sh" scan "$owner" > /dev/null 2>&1 || fail 'scan failed (completed)'
[ ! -f "$owner/state/launches/ctx_old.argv" ] || fail 'completed task kept its record'

# --- a working worker whose text has the limit message: no hit
reset_stub; clean; mkrec ctx_old; worker ctx_old live input_accepted working term_old running
bash "$scripts/continuation.sh" scan "$owner" > /dev/null 2>&1 || fail 'scan failed (working)'
[ ! -d "$owner/state/continuation" ] && [ "$(calls 'terminal read')" = 0 ] || fail 'hit a working worker'

# --- an ended worker whose terminal is gone: record deleted, reported
reset_stub; clean; mkrec ctx_old; worker ctx_old exited settled idle term_old exited
echo '{"ok":true,"result":{"terminals":[]}}' > "$STUB/terminals.json"
bash "$scripts/continuation.sh" scan "$owner" > "$scratch/out" 2>&1 || fail 'scan failed (ended)'
grep -Fq 'scan: ctx_old ended without a checkpoint' "$scratch/out" && [ ! -f "$owner/state/launches/ctx_old.argv" ] || fail 'ended record not handled'

# --- wake: "unverifiable" is never "gone"
echo "{\"payload\":{\"rate_limits\":{\"primary\":{\"used_percent\":10,\"resets_at\":$future}}}}" > "$HOME/.codex/sessions/2026/rollout-1.jsonl"
checkpoint() {
  rm -rf "$owner/state/continuation" "$owner/state/resume"; mkdir -p "$owner/state/continuation"
  printf 'task\tT1\nstatus\tpaused\ndispatch\tctx_old\nterminal\tterm_old\nagent\tcodex\nmodel\t\nfolder\t%s\nargv\t--agent codex --spec x\nstep\ts\ndone\td\nnext\tn\nhits\t1\n' \
    "$owner" > "$owner/state/continuation/T1.tsv"
}
reset_stub; checkpoint; worker ctx_old unverifiable settled idle term_old running
rc=0; bash "$scripts/continuation.sh" wake "$owner" T1 > "$scratch/out" 2> "$scratch/err" || rc=$?
[ "$rc" = 1 ] && grep -Fq 'reconcile: T1 is unverifiable and its terminal is still listed' "$scratch/err" || fail "unverifiable+listed: rc=$rc $(cat "$scratch/err" "$scratch/out")"
[ "$(calls 'orchestration worker-start')" = 0 ] || fail 'started while unverifiable and listed'

reset_stub; checkpoint; worker ctx_old unverifiable settled idle term_old abandoned
echo '{"ok":true,"result":{"terminals":[]}}' > "$STUB/terminals.json"
bash "$scripts/continuation.sh" wake "$owner" T1 > "$scratch/out" 2> "$scratch/err" || fail "unverifiable+gone: $(cat "$scratch/err" "$scratch/out")"
[ "$(calls 'orchestration worker-start')" = 1 ] || fail 'no single new session'

reset_stub; checkpoint; worker ctx_old unverifiable settled idle term_old running
echo '{"ok":true,"result":{"terminals":[]}}' > "$STUB/terminals.json"
rc=0; bash "$scripts/continuation.sh" wake "$owner" T1 > /dev/null 2>&1 || rc=$?
[ "$rc" = 1 ] && [ "$(calls 'orchestration worker-start')" = 0 ] || fail 'unverifiable, running, not listed was called gone'

# --- reload.sh with no .argv file makes no orca call
fresh="$scratch/fresh folder"; mkdir -p "$fresh/state/launches"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$fresh/.orchestrator.json"
reset_stub
( cd "$fresh" && bash "$scripts/reload.sh" < /dev/null > /dev/null 2>&1 ) || true
[ ! -s "$STUB/calls" ] || fail "reload with no launches called orca: $(cat "$STUB/calls")"

echo 'Continuation scan tests passed'
