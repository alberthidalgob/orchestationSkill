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

# The writer keeps stdin open past the deadline without sending any input.
IFS= read -r -t 5 manual_line < <(
  line=$(bash "$script" "$ws" < <(sleep 30 2>/dev/null)) || exit
  printf '%s\n' "$line"
) || fail "manual status line waited for stdin"
[[ "$manual_line" == *'● first'*'pile empty'* ]] || fail "wrong manual status line: $manual_line"

can_forward=0
system_timer=$(command -v timeout || command -v gtimeout || true)
[ -z "$system_timer" ] || can_forward=1
await_forward() {
  # The hook dispatches cmd.exe in the background.
  local attempt
  [ "$can_forward" = 1 ] || return 0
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
[ "$(wc -l < "$ORCA_CALLS")" -eq "$can_forward" ] || fail "unexpected forwards for same input"

render "$changed_input" > /dev/null
await_forward "$changed_input"
[ "$(wc -l < "$ORCA_CALLS")" -eq "$((2 * can_forward))" ] || fail "unexpected forwards for distinct inputs"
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

# From a subfolder the line, and the cache file, are the super's (pile.sh root), never a second key.
mkdir -p "$ws/state/deep dir"
root_out=$(printf '%s\n' "{\"cwd\":\"$ws\"}" | env -u ORCA_PANE_KEY bash "$script")
cache_before=$(cat "$cache")
sub_out=$(printf '%s\n' "{\"cwd\":\"$ws/state/deep dir\"}" | env -u ORCA_PANE_KEY bash "$script")
[ "$sub_out" = "$root_out" ] || fail "subfolder line differs: '$sub_out' vs '$root_out'"
[ "$(cat "$cache")" = "$cache_before" ] || fail "subfolder used another cache key"
[ -z "$(find "$ws/state/deep dir" -name '.statusline.cache*')" ] || fail "subfolder wrote its own cache"
printf '%s\r\n' '- Task: 2026-11-25-moved · projects: demo' > "$ws/state/focus.md"
sub_out=$(printf '%s\n' "{\"cwd\":\"$ws/state/deep dir\"}" | env -u ORCA_PANE_KEY bash "$script")
[[ "$sub_out" == *'● moved'* ]] || fail "subfolder line stale: $sub_out"
root_out=$(printf '%s\n' "{\"cwd\":\"$ws\"}" | env -u ORCA_PANE_KEY bash "$script")
[ "$root_out" = "$sub_out" ] || fail "root line stale after a subfolder run: $root_out"
printf '%s\r\n' '- Task: 2026-11-25-second · projects: demo' > "$ws/state/focus.md"

rm -f "$cache"
mkdir "$cache"
fallback=$(render "$changed_input")
[ "$out" = "$fallback" ] || fail "cache write failure changed the status line"
[[ "$fallback" != *$'\n'* ]] || fail "status line has more than one line"

rm "$USERPROFILE/.orca/agent-hooks/claude-statusline.cmd"
missing_input=${changed_input/30/40}
[ "$(render "$missing_input")" = "$fallback" ] || fail "missing hook changed the line"
! grep -Fqx "$missing_input" "$ORCA_CALLS" || fail "forward ran without an installed hook"
: > "$USERPROFILE/.orca/agent-hooks/claude-statusline.cmd"

if [ "$can_forward" = 1 ]; then
  mkdir "$scratch/hung"
  export PATH="$scratch/hung:$PATH" ORCA_HUNG_PID="$scratch/hung/pid"
  export ORCA_LINE_RETURNED="$scratch/hung/returned" ORCA_REAL_TIMER="$system_timer"
  # Gate the real timeout on the caller receiving the line, without racing a wall clock.
  printf '%s\n' '#!/usr/bin/env bash' \
    'for ((attempt=0; attempt<100; attempt++)); do' \
    '  if [ -e "$ORCA_LINE_RETURNED" ]; then exec "$ORCA_REAL_TIMER" "$@"; fi' \
    '  sleep 0.1' 'done' 'exit 99' > "$scratch/hung/timeout"
  printf '%s\n' '#!/usr/bin/env bash' 'trap "" TERM' 'cat >/dev/null' \
    'printf "%s\n" "$$" > "$ORCA_HUNG_PID"' 'while :; do :; done' > "$scratch/hung/cmd.exe"
  chmod +x "$scratch/hung/cmd.exe" "$scratch/hung/timeout"
  trap '[ ! -s "$ORCA_HUNG_PID" ] || kill -KILL "$(cat "$ORCA_HUNG_PID")" 2>/dev/null || true
    rm -rf "$scratch"' EXIT
  returned=$(render '{}')
  : > "$ORCA_LINE_RETURNED"
  [[ "$returned" == *'● second'* && "$returned" != *$'\n'* ]] || fail "hung hook changed the line"
  for ((attempt=0; attempt<40; attempt++)); do
    [ ! -s "$ORCA_HUNG_PID" ] || break
    sleep 0.05
  done
  [ -s "$ORCA_HUNG_PID" ] || fail "forward did not start after the line returned"
  read -r hung_pid < "$ORCA_HUNG_PID"
  hook_running() {
    local stat_line
    kill -0 "$hung_pid" 2>/dev/null || return 1
    if [ -r "/proc/$hung_pid/stat" ]; then
      read -r stat_line 2>/dev/null < "/proc/$hung_pid/stat" || return 1
      [[ "${stat_line##*) }" != 'Z '* ]]
    fi
  }
  for ((attempt=0; attempt<100; attempt++)); do
    hook_running || break
    sleep 0.05
  done
  ! hook_running || fail "hung hook survived its deadline"
  rm -f "$ORCA_HUNG_PID"
fi
# A sub keeps no focus.md: its line reads the super's (pile.sh focus), and a change there shows.
sub="$ws/subs/demo"
mkdir -p "$sub/state"
printf '%s\n' '{"level":"sub","name":"demo"}' > "$sub/.orchestrator.json"
printf '%s\r\n' '- Task: 2026-11-25-third · projects: demo' > "$ws/state/focus.md"
out=$(printf '{}\n' | env -u ORCA_PANE_KEY bash "$script" "$sub")
[[ "$out" == *'● in focus'* ]] || fail "sub in the super's focus: $out"
printf '%s\r\n' '- Task: 2026-11-25-fourth · projects: other' > "$ws/state/focus.md"
grey=$'\033[38;5;245m'
red=$'\033[38;5;203m'
reset=$'\033[0m'
out=$(printf '{}\n' | env -u ORCA_PANE_KEY bash "$script" "$sub")
[[ "$out" == *"${grey}○ out of focus · pile${reset}"* ]] || fail "sub out of focus was not grey: $out"
printf '%s\r\n' '- Out of focus: demo' >> "$ws/state/focus.md"
out=$(printf '{}\n' | env -u ORCA_PANE_KEY bash "$script" "$ws")
[[ "$out" == *"${grey}off: demo${reset}"* && "$out" != *"$red"* ]] || fail "super line used an alarm color: $out"
printf '%s\r\n' '- Setup: 2026-11-25' > "$ws/state/focus.md"
out=$(printf '{}\n' | env -u ORCA_PANE_KEY bash "$script" "$sub")
[[ "$out" == *"${grey}⚙ setup · pile${reset}"* ]] || fail "sub setup was not grey: $out"
printf '%s\n' '{"message":{"usage":{"input_tokens":160000}}}' >> "$ws/state/session.jsonl"
out=$(printf '%s\n' "$changed_input" | env -u ORCA_PANE_KEY bash "$script" "$ws")
[[ "$out" == *"${red}ctx 160k${reset}"* ]] || fail "hard context limit was not red: $out"
echo "status line cache and forward timeout ok"
printf '%s\n' 'garbled focus' > "$ws/state/focus.md"
out=$(printf '{}\n' | env -u ORCA_PANE_KEY bash "$script" "$sub")
[[ "$out" == *'focus.md unparsed'* ]] || fail "sub did not show an unparsed focus: $out"
echo "status line subfolder and unparsed ok"
# CLAUDE_CONFIG_DIR moves Claude's folder: the limits are written there (N-12).
mkdir -p "$scratch/claude config"
printf '%s\n' '{"rate_limits":{"seven_day":{"used_percentage":55,"resets_at":2000}}}' |
  CLAUDE_CONFIG_DIR="$scratch/claude config" bash "$script" "$ws" > /dev/null
grep -qx 'seven_day 55 2000' "$scratch/claude config/orchestrator-claude-limits" || fail "limits ignored CLAUDE_CONFIG_DIR"
echo "status line CLAUDE_CONFIG_DIR ok"
