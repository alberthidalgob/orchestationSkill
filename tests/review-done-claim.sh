#!/usr/bin/env bash
# Run with bash tests/review-done-claim.sh. Use a disposable Git repository.
set -eu
review=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)/review.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
repo="$scratch/worktree with spaces"
git init -q -b main "$repo"
git -C "$repo" config user.name 'Fixture'
git -C "$repo" config user.email 'fixture@example.com'
git -C "$repo" config commit.gpgsign false
git -C "$repo" config core.abbrev 9
git -C "$repo" config status.showUntrackedFiles no

printf 'base\n' > "$repo/base file"
git -C "$repo" add -- 'base file'
git -C "$repo" commit -qm 'Base commit'
base=$(git -C "$repo" rev-parse HEAD)
git -C "$repo" switch -qc other
git -C "$repo" commit -qm 'Commit on another branch' --allow-empty
other=$(git -C "$repo" rev-parse HEAD)
git -C "$repo" switch -qc worker main
git -C "$repo" commit -qm 'First worker commit' --allow-empty
first=$(git -C "$repo" rev-parse HEAD)
first_short=$(git -C "$repo" rev-parse --short HEAD)
git -C "$repo" commit -qm 'Second worker commit' --allow-empty
second_short=$(git -C "$repo" rev-parse --short HEAD)

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
expect() {
  local expected_status=$1 expected_output=$2 status=0 output
  shift 2
  output=$(bash "$review" done-claim "$@" 2>&1) || status=$?
  [ "$status" = "$expected_status" ] && [ "$output" = "$expected_output" ] ||
    fail "expected exit $expected_status and '$expected_output', got $status: $output"
}

ok_first="ok $first_short First worker commit"
ok_second="ok $second_short Second worker commit"
clean='uncommitted: 0 files'
expect 0 "$ok_second"$'\n'"$ok_first"$'\n'"$clean" "$repo"$'\r' main$'\r' "$second_short"$'\r' "$first"
expect 1 "missing $other"$'\n'"$ok_first"$'\n'"missing $base"$'\nmissing 0000000000000000000000000000000000000000\n'"$clean" \
  "$repo" main "$other" "$first" "$base" 0000000000000000000000000000000000000000

git -C "$repo" mv -- 'base file' 'renamed file'
mkdir -- "$repo/untracked dir"
touch -- "$repo/untracked dir/one" "$repo/untracked dir/two"
expect 1 "$ok_first"$'\nuncommitted: 3 files' "$repo" main "$first"
expect 2 'usage: review.sh done-claim <worktree> <base> <sha>...' "$repo" main

echo 'Review done-claim tests passed'
