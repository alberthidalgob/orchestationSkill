#!/usr/bin/env bash
# Run with bash tests/pile-focus.sh. pile.sh focus: a sub reads its focus from the super's
# state/focus.md, read-only; reload.sh prints it for a sub. Scratch folders, a stubbed Orca.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/bin"
printf '%s\n' '#!/usr/bin/env bash' 'exit 99' > "$scratch/bin/orca"
chmod +x "$scratch/bin/orca"
export PATH="$scratch/bin:$PATH"

fail() { echo "FAIL: $*" >&2; exit 1; }
ws="$scratch/my workspace"
mkdir -p "$ws/state" "$ws/subs/sub a/state" "$ws/subs/sub b"
printf '%s\n' '{"level":"super","name":"super","projects":[{"name":"A","path":"/x/a"},{"name":"B","path":"/x/b"}]}' > "$ws/.orchestrator.json"
printf '%s\r\n' '{' '  "level": "sub",' '  "name": "sub-a",' '  "projects": [ { "name": "A", "path": "C:\\x\\a" } ]' '}' > "$ws/subs/sub a/.orchestrator.json"
printf '%s\n' '{"level":"sub","name":"sub-b","projects":[{"name":"B","path":"/x/b"}]}' > "$ws/subs/sub b/.orchestrator.json"
# The sub's own copy says the opposite: it must be ignored.
printf '%s\n' '- out of focus' > "$ws/subs/sub a/state/focus.md"

focus() { bash "$scripts/pile.sh" focus "$1"; }
expect() { # expect <sub folder> <line>
  local got; got=$(focus "$1") || fail "pile.sh focus failed on $1"
  [ "$got" = "$2" ] || fail "focus of $1: got '$got', want '$2'"
}

printf '%s\r\n' '# Focus' '- Task: 2026-11-25-login · projects: A · since 2026-11-25 10:00' \
  '- Out of focus (pile): sub-b' > "$ws/state/focus.md"
before=$(cd "$ws" && find . -type f -exec cat {} + | cksum)
expect "$ws/subs/sub a" 'in focus: 2026-11-25-login'
expect "$ws/subs/sub b" 'out of focus'
after=$(cd "$ws" && find . -type f -exec cat {} + | cksum)
[ "$before" = "$after" ] || fail "pile.sh focus wrote a file"

printf '%s\n' '- Task: 2026-11-25-api · projects: A, B · since 2026-11-25 11:00' > "$ws/state/focus.md"
expect "$ws/subs/sub b" 'in focus: 2026-11-25-api'

printf '%s\n' '- Project: B · since 2026-11-25 11:00' > "$ws/state/focus.md"
expect "$ws/subs/sub b" 'in focus: B (no task)'
expect "$ws/subs/sub a" 'out of focus'

printf '%s\n' '- Setup: since 2026-11-25 12:00' > "$ws/state/focus.md"
expect "$ws/subs/sub a" 'setup'
expect "$ws/subs/sub b" 'setup'

printf '%s\n' 'nothing parseable' > "$ws/state/focus.md"
expect "$ws/subs/sub a" 'out of focus'

rm "$ws/state/focus.md"
expect "$ws/subs/sub a" 'out of focus'
expect "$scratch/no such folder" 'out of focus'
mkdir -p "$scratch/lonely"
printf '%s\n' '{"level":"sub","name":"lonely","projects":[{"name":"A","path":"/x"}]}' > "$scratch/lonely/.orchestrator.json"
expect "$scratch/lonely" 'out of focus'

# reload.sh for a sub prints the super's focus, not its own copy, and still the out-of-focus rule.
printf '%s\n' '- Task: 2026-11-25-login · projects: A · since 2026-11-25 10:00' > "$ws/state/focus.md"
for mode in "" "--summary"; do
  out=$(bash "$scripts/reload.sh" $mode "$ws/subs/sub a")
  grep -qx 'in focus: 2026-11-25-login' <<< "$out" || fail "sub reload $mode did not print the super's focus"
  if grep -qx -- '- out of focus' <<< "$out"; then fail "sub reload $mode printed its own focus.md"; fi
  grep -q 'Out of focus: a question goes to the pile' <<< "$out" || fail "sub reload $mode lost the routing rule"
done
out=$(bash "$scripts/reload.sh" "$ws/subs/sub b")
grep -qx 'out of focus' <<< "$out" || fail "sub b reload did not print out of focus"

echo "pile focus ok"
