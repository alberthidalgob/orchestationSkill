#!/usr/bin/env bash
set -eu

scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
workspace="$scratch/work space"
mkdir -p "$scratch/empty-bin" "$workspace/reports"
touch "$workspace/.orchestrator.json"
unset CLAUDE_PROJECT_DIR

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# Keep the guard from adding the system utilities back during this test.
printf '%s\n' 'readonly PATH' > "$scratch/readonly-path"
for command in 'git status' 'printf \"ready\"'; do
  output=$(printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}\r\n' "$command" |
    PATH="$scratch/empty-bin" BASH_ENV="$scratch/readonly-path" "$BASH" "$scripts/guard.sh" 2>&1) ||
    fail "early exit failed: $output"
  [ -z "$output" ] || fail "unexpected output on early exit: $output"
done

# Ids around tool_input that contain a trigger word must not defeat the early exit.
output=$(printf '{"session_id":"4cd2-abcd","transcript_path":"C:\\x\\state\\sessions.jsonl","tool_name":"Bash","tool_input":{"command":"git status"},"tool_use_id":"toolu_cdcd"}
' |
  PATH="$scratch/empty-bin" BASH_ENV="$scratch/readonly-path" "$BASH" "$scripts/guard.sh" 2>&1) ||
  fail "early exit failed with ids around tool_input: $output"
[ -z "$output" ] || fail "unexpected output with ids around tool_input: $output"

shell_input() { # tool and command with JSON escapes already applied
  printf '{"tool_name":"%s","cwd":"%s","tool_input":{"command":"%s"}}\r\n' "$1" "$workspace" "$2"
}

expect_block() {
  local message=$1 input=$2 status=0 output
  shift 2
  output=$(printf '%s\n' "$input" | "$BASH" "$@" 2>&1) || status=$?
  [ "$status" = 2 ] && [[ $output == *"$message"* ]] || fail "expected $message, got exit $status: $output"
}

expect_allowed() {
  local input=$1 output
  shift
  output=$(printf '%s\n' "$input" | "$BASH" "$scripts/guard.sh" "$@" 2>&1) || fail "expected allow: $output"
  [ -z "$output" ] || fail "unexpected guard output: $output"
}

both=$(shell_input Bash 'echo changed > reports/debug.log; cd ..')
expect_block 'guard-cd.sh): changing directory' "$both" "$scripts/guard.sh"
expect_block 'guard-cd.sh): changing directory' "$both" "$scripts/codex-hook.sh" guard "$workspace"
expect_block 'guard-cd.sh): changing directory' "$both" "$scripts/codex-hook.sh" guard-cd
expect_block 'guard-records.sh): reports/debug.log' "$both" "$scripts/codex-hook.sh" guard-records

# Shell quoting and continuation can split a trigger on the wire.
expect_block 'guard-cd.sh): changing directory' "$(shell_input Bash 'c\"\"d ..')" "$scripts/guard.sh"
expect_block 'guard-cd.sh): changing directory' "$(shell_input Bash 'c\\\nd ..')" "$scripts/guard.sh"
expect_block 'guard-cd.sh): changing directory' "$(shell_input PowerShell 'sL\t..')" "$scripts/guard.sh"
expect_block 'guard-records.sh): reports/decisions.md' \
  "$(shell_input Bash 'echo changed > repo\"\"rts/deci\"\"sions.md')" "$scripts/guard.sh"

raw='orca orchestration send --subject \"test message\"'
printf -v wrapped 'bash %q %q orchestration send --subject %q' "$scripts/orca.sh" "$workspace" 'test message'
printf '{"debug":true}\r\n' > "$workspace/.orchestrator.json"
expect_block "$wrapped" "$(shell_input Bash "echo ready; $raw")" "$scripts/guard.sh"
expect_block "$wrapped" "$(shell_input Bash "MSYS_NO_PATHCONV=1 $raw")" "$scripts/guard.sh"
expect_block "$wrapped" "$(shell_input Bash 'or\"\"ca orchestration send --subject \"test message\"')" "$scripts/guard.sh"
expect_allowed "$(shell_input Bash "bash \\\"$scripts/orca.sh\\\" \\\"$workspace\\\" orchestration send > reports/debug.log")"
expect_allowed "$(shell_input Bash "bash \\\"$scripts/record.sh\\\" debug \\\"$workspace\\\" 'orca orchestration send'")"
expect_allowed "$(shell_input Bash 'orca orchestration send --help')"
expect_allowed "$(shell_input Bash 'echo orca orchestration send')"

parent=$workspace
workspace=$scratch
expect_block "$wrapped" "$(shell_input Bash "$raw")" "$scripts/guard.sh" "$parent"
workspace="$parent/child"
mkdir "$workspace"
expect_block "$wrapped" "$(shell_input Bash "$raw")" "$scripts/guard.sh"
printf '{"debug":false}\n' > "$workspace/.orchestrator.json"
expect_allowed "$(shell_input Bash "$raw")" "$parent"
workspace=$parent
printf '{"debug":false}\n' > "$workspace/.orchestrator.json"
expect_allowed "$(shell_input Bash "$raw")"

echo 'Combined guard tests passed'
