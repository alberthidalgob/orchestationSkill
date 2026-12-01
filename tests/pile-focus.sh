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

# A file not in the format: "unparsed", so the super sees its file is wrong.
printf '%s\n' 'nothing parseable' > "$ws/state/focus.md"
expect "$ws/subs/sub a" 'unparsed'
printf '%s\n' '# Focus' 'Task 2026-11-25-login, projects A' > "$ws/state/focus.md"
expect "$ws/subs/sub a" 'unparsed'
printf '%s\n' '- Task: 2026-11-25-login · since 2026-11-25 10:00' > "$ws/state/focus.md"
expect "$ws/subs/sub a" 'unparsed'
# No focus line, only other bullets (open questions): out of focus, not unparsed.
printf '%s\n' '# Focus' '- Open: Q-001 to sub-b, deadline' > "$ws/state/focus.md"
expect "$ws/subs/sub a" 'out of focus'
# Hand-written with another case: keys, task ID and project names match in any case.
printf '%s\n' '- task: 2026-11-25-Login · Projects: a, b · since 2026-11-25 10:00' > "$ws/state/focus.md"
expect "$ws/subs/sub a" 'in focus: 2026-11-25-Login'
printf '%s\n' '- PROJECT: b' > "$ws/state/focus.md"
expect "$ws/subs/sub b" 'in focus: b (no task)'

rm "$ws/state/focus.md"
expect "$ws/subs/sub a" 'out of focus'
expect "$scratch/no such folder" 'out of focus'
mkdir -p "$scratch/lonely"
printf '%s\n' '{"level":"sub","name":"lonely","projects":[{"name":"A","path":"/x"}]}' > "$scratch/lonely/.orchestrator.json"
expect "$scratch/lonely" 'out of focus'

# set-focus writes the one format focus reads; other lines of the file stay.
set_focus() { bash "$scripts/pile.sh" set-focus "$ws" "$@" > /dev/null || fail "set-focus $* failed"; }
printf '%s\n' '# Focus' '- Task: old · projects: A' '- Out of focus (pile): sub-b' '- Open: Q-001' > "$ws/state/focus.md"
set_focus task 2026-11-26-pay A B
grep -c '^- Task: 2026-11-26-pay · projects: A, B · since [0-9-]* [0-9:]*$' "$ws/state/focus.md" | grep -qx 1 ||
  fail "set-focus task wrote: $(cat "$ws/state/focus.md")"
grep -q '^- Task: old' "$ws/state/focus.md" && fail "set-focus kept the old focus line"
grep -qx -- '- Open: Q-001' "$ws/state/focus.md" && grep -qx -- '- Out of focus (pile): sub-b' "$ws/state/focus.md" ||
  fail "set-focus lost the other lines"
expect "$ws/subs/sub a" 'in focus: 2026-11-26-pay'
expect "$ws/subs/sub b" 'in focus: 2026-11-26-pay'
set_focus task 2026-11-26-ui a
expect "$ws/subs/sub a" 'in focus: 2026-11-26-ui'
expect "$ws/subs/sub b" 'out of focus'
set_focus project B
grep -q '^- Project: B · since ' "$ws/state/focus.md" || fail "set-focus project"
expect "$ws/subs/sub b" 'in focus: B (no task)'
expect "$ws/subs/sub a" 'out of focus'
set_focus setup
grep -q '^- Setup: since ' "$ws/state/focus.md" || fail "set-focus setup"
expect "$ws/subs/sub a" 'setup'
printf -- '- Open question: Q-001 (interrupt: no)\n' >> "$ws/state/focus.md"
set_focus clear
grep -qi '^- \(task\|project\|setup\)' "$ws/state/focus.md" && fail "set-focus clear left a focus line"
grep -q '^- Open question: Q-001' "$ws/state/focus.md" || fail "set-focus clear dropped an open question"
expect "$ws/subs/sub a" 'out of focus'
rm -f "$ws/state/focus.md"
set_focus clear
[ ! -e "$ws/state/focus.md" ] || fail "set-focus clear on no file created one"
set_focus project A
[ "$(grep -c . "$ws/state/focus.md")" -eq 2 ] || fail "set-focus on no file: $(cat "$ws/state/focus.md")"
expect "$ws/subs/sub a" 'in focus: A (no task)'
ls "$ws/state" | grep -q '^\.focus' && fail "set-focus left a temporary file"
for bad in "task" "task id" "task 'a b' A" "task x A,B" "project" "project A B" "setup x" "nope"; do
  eval "set -- $bad"
  if bash "$scripts/pile.sh" set-focus "$ws" "$@" 2>/dev/null; then fail "set-focus accepted: $bad"; fi
done
if bash "$scripts/pile.sh" set-focus "$ws/subs/sub a" setup 2>/dev/null; then fail "set-focus accepted a sub folder"; fi
# Free text as the focus: the error names the four forms and where free text goes.
if err=$(bash "$scripts/pile.sh" set-focus "$ws" "fix the login page" 2>&1); then fail "set-focus accepted free text"; fi
[ "$err" = "pile.sh: bad focus form: fix the login page. The focus is one of: task <task ID> <project>..., project <project>, setup, clear. Free text goes in the task's spec, not the focus." ] ||
  fail "wrong message for free text: $err"
# root: the nearest orchestrator folder, from the folder or a subfolder.
mkdir -p "$ws/subs/sub a/state/deep"
[ "$(bash "$scripts/pile.sh" root "$ws/subs/sub a/state/deep")" = "$(cd "$ws/subs/sub a" && pwd -P)" ] || fail "root from a subfolder"
if bash "$scripts/pile.sh" root "$scratch" 2>/dev/null; then fail "root found a folder above the scratch"; fi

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
