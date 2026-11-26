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

echo 'Review tests passed'
