#!/usr/bin/env bash
# Run with bash tests/statusline.sh. A stub cmd.exe records forwarded inputs.
set -eu
cd "$(dirname "$0")/.."
script=.claude/skills/orchestrator/scripts/statusline.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home" USERPROFILE="$scratch/profile"
export ORCA_PANE_KEY=test ORCA_CALLS="$scratch/calls"
export PATH="$scratch/bin:$PATH"
ws="$scratch/my workspace"
mkdir -p "$scratch/bin" "$HOME/.claude" "$USERPROFILE/.orca/agent-hooks" "$ws/state"
: > "$USERPROFILE/.orca/agent-hooks/claude-statusline.cmd"
: > "$ORCA_CALLS"
printf '%s\n' '#!/usr/bin/env bash' 'exit 99' > "$scratch/bin/orca"
printf '%s\n' '#!/usr/bin/env bash' 'input=$(cat)' 'printf "%s\n" "$input" >> "$ORCA_CALLS"' > "$scratch/bin/cmd.exe"
chmod +x "$scratch/bin/orca" "$scratch/bin/cmd.exe"
printf '%s\n' '{"level":"super","name":"test"}' > "$ws/.orchestrator.json"
printf '%s\r\n' '- Task: 2026-11-25-first · projects: demo' > "$ws/state/focus.md"
printf '%s\n' '{"message":{"usage":{"input_tokens":1000}}}' > "$ws/state/session.jsonl"

fail() { echo "FAIL: $*" >&2; exit 1; }
render() { printf '%s\n' "$1" | bash "$script" "$ws"; }
await_forward() {
  # The hook dispatches cmd.exe in the background.
  local attempt
  for ((attempt=0; attempt<40; attempt++)); do
    grep -Fqx "$1" "$ORCA_CALLS" && return
    sleep 0.05
  done
  fail "input was not forwarded"
}
input='{"transcript_path":"state/session.jsonl","rate_limits":{"five_hour":{"used_percentage":20,"resets_at":1000}}}'
changed_input=${input/20/30}
first=$(render "$input")
await_forward "$input"
[[ "$first" == *'● first'*'pile empty'*'ctx 1k'* ]] || fail "wrong status line"
cache="$ws/state/.statusline.cache"
[ -f "$cache" ] || fail "no workspace cache"
second=$(render "$input")
[ "$first" = "$second" ] || fail "cached output differs"
[ "$(wc -l < "$ORCA_CALLS")" -eq 1 ] || fail "same input was forwarded twice"

render "$changed_input" > /dev/null
await_forward "$changed_input"
[ "$(wc -l < "$ORCA_CALLS")" -eq 2 ] || fail "expected one forward for each distinct input"
grep -qx 'five_hour 30 1000' "$HOME/.claude/orchestrator-claude-limits" || fail "new limits were not saved"

printf '%s\r\n' '- Task: 2026-11-25-second · projects: demo' > "$ws/state/focus.md"
out=$(render "$changed_input")
[[ "$out" == *'● second'* ]] || fail "focus change did not invalidate the cache"
mkdir -p "$ws/subs/demo/reports"
printf '%s\n' '### P-demo-001 · 2026-11-25 12:00 · T-1 · decision · waiting' > "$ws/subs/demo/reports/outbox.md"
out=$(render "$changed_input")
[[ "$out" == *'pile: 1 decision (1 waiting)'* ]] || fail "new pile outbox did not invalidate the cache"
printf '%s\n' '{"message":{"usage":{"input_tokens":20000}}}' >> "$ws/state/session.jsonl"
out=$(render "$changed_input")
[[ "$out" == *'ctx 20k'* ]] || fail "transcript change did not invalidate the cache"

rm -f "$cache"
mkdir "$cache"
fallback=$(render "$changed_input")
[ "$out" = "$fallback" ] || fail "cache write failure changed the status line"
[[ "$fallback" != *$'\n'* ]] || fail "status line has more than one line"
echo "status line cache ok"
