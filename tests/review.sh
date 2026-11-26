#!/usr/bin/env bash
set -eu
review=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)/review.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
super="$scratch/super folder"
sub="$super/subs/my sub"
mkdir -p "$sub"
printf '%s\n' '{"level":"super","review":{"enabled":false}}' > "$super/.orchestrator.json"
printf '%s\n' '{"level":"sub"}' > "$sub/.orchestrator.json"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
expect() {
  local expected_status=$1 expected_output=$2 status=0 output
  shift 2
  output=$(bash "$review" "$@" 2>&1) || status=$?
  [ "$status" = "$expected_status" ] && [ "$output" = "$expected_output" ] ||
    fail "review $* gave exit $status and '$output'"
}

off="off: review.enabled is false in the super's .orchestrator.json"
expect 1 "$off" "$sub" spec
(cd "$sub" && expect 1 "$off" . spec)
(cd "$super" && expect 1 "$off" 'subs/my sub' spec)
expect 1 "review.sh: folder not found: $sub/missing" "$sub/missing" spec

export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
project="$scratch/project folder"
git init -q -b main "$project"
git -C "$project" config core.autocrlf false
git -C "$project" commit -qm base --allow-empty
git -C "$project" switch -qc change
printf '%s\n' '{"level":"sub","projects":[{"path":"../../../project folder"}]}' > "$sub/.orchestrator.json"
mkdir -p "$project/test" "$project/pkg/__tests__" "$project/tests"
for path in 'a.sh' 'b file.sh' 'c.sh' 'test/check.sh' 'tests/check.sh' 'pkg/__tests__/check.sh' 'check.test.sh'; do
  printf '%s\n' "$path" > "$project/$path"
done
git -C "$project" add .
git -C "$project" commit -qm 'three code files and four tests'
expect 0 'short path: ok' short-path "$sub"
git -C "$project" branch active-prime
for path in e.sh f.sh g.sh check_test.sh check.spec.sh; do
  printf '%s\n' "$path" > "$project/$path"
done
git -C "$project" add .
git -C "$project" commit -qm 'three more code files and two tests'
expect 0 'short path: no (6 code files)' short-path "$sub"
(cd "$project" && expect 0 'short path: no (6 code files)' short-path .)
expect 0 'short path: ok' short-path "$sub" active-prime
worker="$scratch/worker checkout"
git -C "$project" worktree add -q --detach "$worker" active-prime
(cd "$worker" && expect 0 'short path: ok' short-path "$sub" main)

mkdir "$sub/state"
printf '%s\r\n' '| Original | Prime | Created | Used by | Status |' \
  '|---|---|---|---|---|' '| main | stale | today | nobody | discarded |' \
  '| main | `active-prime` | today | worker | active |' > "$sub/state/branches.md"
expect 0 'short path: ok' short-path "$sub"
printf '%s\r\n' '## Contracts map' '| ID | Paths |' '|---|---|' \
  '| C-001 | `docs/api.md`, `check_*.sh` |' > "$sub/memory.md"
expect 0 'short path: no (contract path check_test.sh)' short-path "$sub"
printf '%s\n' '## Contract paths' '- `b file.sh`' > "$sub/memory.md"
git -C "$project" mv 'b file.sh' 'tests/b file.sh'
git -C "$project" commit -qm 'rename a contract path'
expect 0 'short path: no (contract path b file.sh)' short-path "$sub"

if bash "$review" short-path "$sub" no-such-base > "$scratch/stdout" 2> "$scratch/stderr"; then
  fail 'invalid base was accepted'
else
  [ "$?" = 1 ] && [ ! -s "$scratch/stdout" ] &&
    grep -Fq 'cannot compare no-such-base...HEAD' "$scratch/stderr" || fail 'diff error was unclear'
fi
printf '%s\n' '{"level":"sub","short_path":false}' > "$sub/.orchestrator.json"
expect 0 'short path: no (disabled)' short-path "$sub" no-such-base

echo 'Review tests passed'
