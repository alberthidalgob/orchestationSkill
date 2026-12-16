#!/usr/bin/env bash
# Run with bash tests/reload.sh. Scratch workspaces and a stubbed Orca.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/bin"
cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  'terminal list')
    if [ "${TERMINAL_OPEN:-0}" = 1 ]; then
      echo '{"ok":true,"result":{"terminals":[{"handle":"term_old","state":"running"}]}}'
    else
      echo '{"ok":true,"result":{"terminals":[]}}'
    fi ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"
export PATH="$scratch/bin:$PATH"

fail() { echo "FAIL: $*" >&2; exit 1; }
ws="$scratch/my workspace"
mkdir -p "$ws/state/resume" "$ws/memory"
printf '%s\n' '{"level":"super","name":"test"}' > "$ws/.orchestrator.json"
printf '%s\r\n' '# Focus' '- Task: T-focus · projects: demo' '## Open decisions' \
  '- Open: Choose the demo deadline (item #17)' > "$ws/state/focus.md"
printf '%s\n' 'A lesson for the whole workspace.' > "$ws/memory/lessons.md"
printf '%s\n' '### A note for later' > "$ws/state/notes.md"
printf '%s\n' 'queued command' > "$ws/state/resume/claude.queue"

summary=$(bash "$scripts/reload.sh" --summary "$ws")
grep -q 'Task: T-focus' <<< "$summary" || fail "summary omitted the focus task"
grep -q 'Choose the demo deadline' <<< "$summary" || fail "summary omitted the open decision"
grep -q '^## Health$' <<< "$summary" || fail "summary omitted health"
grep -q '^## Usage limit$' <<< "$summary" || fail "summary omitted the usage limit"
grep -q '^- claude: 1 queued command(s)' <<< "$summary" || fail "summary omitted the queued command"
if grep -qE 'A lesson|A note|## Configuration|## Session lock|## Pile|## Open tasks' <<< "$summary"; then
  fail "summary printed full memory"
fi
workspace=$(cd "$ws" && (pwd -W 2>/dev/null || pwd))
[ "${summary##*$'\n'}" = "Full memory: bash \"$scripts/reload.sh\" \"$workspace\"" ] ||
  fail "summary did not end with the full reload command"
full=$(bash "$scripts/reload.sh" "$ws")
grep -q 'A lesson for the whole workspace' <<< "$full" || fail "full reload omitted lessons"
grep -q 'A note for later' <<< "$full" || fail "full reload omitted note titles"

# V3-07: the header names exactly the printed sections; a bot's summary gives the full-memory command.
titles() { grep '^## ' | sed 's/^## //; s/ (.*//' | paste -sd, - | sed 's/,/, /g'; }
[ "$(sed -n 2p <<< "$full")" = "Printed: $(titles <<< "$full"). Long files are cut, and each cut names its file." ] ||
  fail "full header does not match the sections: $(sed -n 2p <<< "$full")"
summary_header=$(sed -n 2p <<< "$summary")
[[ "$summary_header" == "Printed: $(titles <<< "$summary"). Not printed: "*"Full memory"* ||
   "$summary_header" == "Printed: $(titles <<< "$summary"). Not printed: "*"run the full memory: bash \"$scripts/reload.sh\" \"$workspace\"" ]] ||
  fail "summary header does not match: $summary_header"
# Lessons: the last 30 lines and a pointer to the older ones.
seq 1 100 | sed 's/^/- lesson /' > "$ws/memory/lessons.md"
full=$(bash "$scripts/reload.sh" "$ws")
lessons=$(awk '/^## Lessons/ { on = 1; next } /^## / { on = 0 } on && NF' <<< "$full")
[ "$(grep -c '^- lesson' <<< "$lessons")" -eq 30 ] || fail "lessons not cut to 30 lines"
grep -qx -- '- lesson 100' <<< "$lessons" && ! grep -qx -- '- lesson 70' <<< "$lessons" || fail "lessons did not keep the most recent"
grep -qx '(70 older lines: memory/lessons.md)' <<< "$lessons" || fail "lessons cut without a pointer"
# Configuration: a config equal to the defaults prints only level and name.
cp "$scripts/../templates/orchestrator.example.json" "$ws/.orchestrator.json"
config=$(bash "$scripts/reload.sh" "$ws" | awk '/^## Configuration/ { on = 1; next } /^## / { on = 0 } on && NF')
[ "$config" = $'level = "super"\nname = "super-orchestrator"' ] || fail "default config printed more than level and name: $config"
printf '%s\n' '{"level":"super","name":"test","debug":true}' > "$ws/.orchestrator.json"
bash "$scripts/reload.sh" "$ws" | grep -qx 'debug = true' || fail "a key off the defaults was not printed"
printf '%s\n' '{"level":"super","name":"test"}' > "$ws/.orchestrator.json"
printf '%s\n' 'A lesson for the whole workspace.' > "$ws/memory/lessons.md"

sub="$scratch/sub"
project="$scratch/demo project"
mkdir -p "$sub" "$project"
project_path=$(cd "$project" && (pwd -W 2>/dev/null || pwd))
printf '{"level":"sub","name":"demo","projects":[{"path":"%s"}]}\n' "$project_path" > "$sub/.orchestrator.json"
printf '%s\n' 'A project rule.' > "$project/AGENTS.md"
hash=$(sha256sum < "$project/AGENTS.md" | cut -c1-12 | tr 'a-f' 'A-F')
fingerprint() {
  printf '%s\r\n' '## Fingerprints' '| File | SHA-256 | Checked |' '|---|---|---|' \
    "| AGENTS.md | $1 | 2026-11-25 |" > "$sub/PROJECT-MAP.md"
  bash "$scripts/reload.sh" "$sub"
}

result=$(fingerprint "$hash")
grep -q '^All 1 files unchanged' <<< "$result" || fail "upper-case hash prefix did not match"
for bad_hash in '' ABCDEF01234 GBCDEF012345; do
  result=$(fingerprint "$bad_hash")
  grep -Fqx -- '- AGENTS.md: changed (bad hash)' <<< "$result" || fail "invalid hash accepted: '$bad_hash'"
done
printf '%s\n' 'A different rule.' > "$project/AGENTS.md"
result=$(fingerprint "$hash")
grep -Fqx -- '- AGENTS.md: changed' <<< "$result" || fail "valid mismatching prefix did not report change"

# Routing rule: printed for a sub (full and summary), never for a super.
for mode in "" "--summary"; do
  out=$(bash "$scripts/reload.sh" $mode "$sub")
  grep -q "Out of focus: a question goes to the pile" <<< "$out" || fail "sub reload $mode omitted the routing rule"
  grep -q 'roles/sub.md' <<< "$out" || fail "sub reload $mode rule did not point to roles/sub.md"
  out=$(bash "$scripts/reload.sh" $mode "$ws")
  if grep -q "Out of focus: a question goes to the pile" <<< "$out"; then fail "super reload $mode printed the routing rule"; fi
done

# Completion guidance follows the session kind in state/lock.md.
mkdir -p "$sub/state"
for kind in 'dispatch (sub)' 'agent session (independent sub)'; do
  printf '%s\r\n' '- Identity: x' "- Kind: $kind" > "$sub/state/lock.md"
  for mode in "" "--summary"; do
    out=$(bash "$scripts/reload.sh" $mode "$sub")
    if [ "${kind%% *}" = agent ]; then
      grep -q 'mail it to the super' <<< "$out" && ! grep -q 'one `worker_done`' <<< "$out" ||
        fail "independent sub $mode was not told to mail its report"
    else
      grep -q 'one `worker_done`' <<< "$out" && ! grep -q 'mail it to the super' <<< "$out" ||
        fail "dispatched sub $mode lost the worker_done sentence"
    fi
  done
done
rm "$sub/state/lock.md"

checkout="$scratch/worktree with spaces"
mkdir -p "$checkout" "$sub/reports"
touch "$checkout/.git"
printf '%s\r\n' '- Identity: term_old' '- Kind: terminal' > "$sub/state/lock.md"
printf '%s\r\n' '- timestamp · T-finished · closed' > "$sub/reports/index.md"
printf '%s\r\n' "- timestamp · opened · term_old · T-finished · code · codex · $checkout · transcript: path" > "$sub/reports/sessions-log.md"
out=$(bash "$scripts/reload.sh" "$sub")
grep -Fq 'Session lock for term_old remains' <<< "$out" || fail 'dead lock absent from Health'
grep -Fq "Finished task T-finished still has a worktree at $checkout" <<< "$out" || fail 'finished checkout absent from Health'
out=$(TERMINAL_OPEN=1 bash "$scripts/reload.sh" "$sub")
! grep -Fq 'Session lock for term_old remains' <<< "$out" || fail 'live lock flagged by Health'
cat > "$scratch/without-timeout" <<'EOF'
command() {
  if [ "$*" = '-v timeout' ]; then return 1; fi
  builtin command "$@"
}
timeout() { return 99; }
EOF
out=$(BASH_ENV="$scratch/without-timeout" bash "$scripts/reload.sh" "$sub")
grep -Fq 'Session lock for term_old remains' <<< "$out" || fail 'Health needs timeout on this host'
rm "$checkout/.git" "$sub/state/lock.md" "$sub/reports/index.md" "$sub/reports/sessions-log.md"

# Line limits: 50 by default (RELOAD_MAX_LINES overrides), open tasks 20 and focus 10 at turn start.
seq 1 60 | sed 's/^/task line /' > "$ws/state/tasks.md"
seq 1 30 | sed 's/^/focus line /' > "$ws/state/focus.md"
out=$(bash "$scripts/reload.sh" "$ws")
grep -qx 'task line 50' <<< "$out" && ! grep -qx 'task line 51' <<< "$out" || fail "open tasks not cut at 50"
grep -q '^… (10 more lines in state/tasks.md)$' <<< "$out" || fail "no tail count at 50"
out=$(RELOAD_MAX_LINES=55 bash "$scripts/reload.sh" "$ws")
grep -qx 'task line 55' <<< "$out" && ! grep -qx 'task line 56' <<< "$out" || fail "RELOAD_MAX_LINES ignored"
out=$(RELOAD_SOURCE="turn start" bash "$scripts/reload.sh" "$ws")
grep -qx 'task line 20' <<< "$out" && ! grep -qx 'task line 21' <<< "$out" || fail "compact open tasks not cut at 20"
grep -qx 'focus line 10' <<< "$out" && ! grep -qx 'focus line 11' <<< "$out" || fail "compact focus not cut at 10"

# Both JSON hooks strip control bytes and still preserve escaped text and line breaks.
printf 'hook marker: A\000\010\013\014\016\033\037B\t"C:\\dir"\r\nnext line\n' > "$ws/memory/lessons.md"
agy=$(printf '%s\n' '{"hookEventName":"PreInvocation","invocationNum":0}' |
  CLAUDE_PROJECT_DIR="$ws" bash "$scripts/reload.sh")
codex=$(bash "$scripts/codex-hook.sh" reload "$ws")
check_hook_json() {
  local fields
  fields=$(printf '%s\n' "$1" | awk -f "$scripts/json-fields.awk") || fail "invalid $2 JSON"
  grep -Fq "$2"$'\tstring\t' <<< "$fields" || fail "missing hook context at $2"
  grep -Fq 'hook marker: AB\t\"C:\\dir\"\nnext line' <<< "$fields" || fail "incorrect hook escaping at $2"
}
check_hook_json "$agy" /injectSteps/0/ephemeralMessage
check_hook_json "$codex" /hookSpecificOutput/additionalContext
echo "reload ok"
