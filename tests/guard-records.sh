#!/usr/bin/env bash
set -eu

guard=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)/guard-records.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
workspace="$scratch/workspace"
mkdir -p "$workspace/state/pending-records.d" "$workspace/reports/tasks/a" "$scratch/outside/state"
touch "$workspace/.orchestrator.json" "$workspace/state/tasks.md"

json_string() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//$'\r'/\\r}
  value=${value//$'\n'/\\n}
  value=${value//$'\t'/\\t}
  printf '"%s"' "$value"
}

expect() {
  local expected=$1 value=$2 tool=${3:-Bash} key=${4:-command} actual=0 output
  output=$(printf '{"tool_name":"%s","cwd":%s,"tool_input":{"%s":%s}}\r\n' \
    "$tool" "$(json_string "$workspace")" "$key" "$(json_string "$value")" | bash "$guard" 2>&1) || actual=$?
  if [ "$actual" != "$expected" ]; then
    printf 'Expected exit %s, got %s for %q (%s)\n' "$expected" "$actual" "$value" "$output" >&2
    exit 1
  fi
}

expect 2 'state/tasks.md' Edit file_path
expect 2 'state/tasks.md' Write file_path
expect 2 'state/tasks.md' MultiEdit file_path
expect 0 'state/sessions.md' Write file_path
expect 0 "$scratch/outside/state/tasks.md" Edit file_path
expect 2 $'*** Begin Patch\n*** Update File: state/tasks.md\n*** End Patch' apply_patch input
expect 2 $'*** Begin Patch\n*** Delete File: reports/index.md\n*** End Patch' apply_patch patch
expect 0 $'*** Add File: state/missing.md' apply_patch input
expect 2 'echo x > reports/debug.log'
expect 2 'echo x >> "reports/decisions.md"'
expect 2 "echo x > 'reports/tasks/a/decisions.md'"
expect 2 'echo x > reports/index.md'
expect 2 'echo x > reports/sessions-log.md'
expect 2 'echo x > state/sessions.md'
expect 2 'echo x > state/pending-records'
expect 2 'echo x > state/pending-records.d/a.body'
expect 2 'echo x | tee state/tasks.md'
expect 2 'mv x state/tasks.md'
expect 2 'sed -n -i "s/x/y/" state/tasks.md'
expect 2 'perl -pi -e "s/x/y/" state/tasks.md'
expect 2 'Add-Content state\tasks.md x' PowerShell
expect 2 'Set-Content state/tasks.md x' PowerShell
expect 2 'Out-File state/tasks.md' PowerShell
expect 2 'Clear-Content state/tasks.md' PowerShell
expect 2 'ac state/tasks.md x' PowerShell
expect 2 'sc state/tasks.md x' PowerShell
expect 0 'cat state/tasks.md 2>&1 > /dev/null'
expect 0 'grep x state/tasks.md'
expect 0 'git diff -- reports/decisions.md'
expect 0 'bash "a path/record.sh" decision . a t me yes < state/tasks.md'
expect 0 'bash --norc "a path/record.sh" decision . a t me yes > reports/debug.log'
expect 0 'bash scripts/orca.sh status > reports/debug.log'

expect 2 'cp x state/decisions.md'
expect 2 '/bin/cp x state/decisions.md'
expect 2 'rm reports/x.md'
expect 2 'bash record.sh decision . a t me yes && echo y > state/tasks.md'
expect 2 $'bash record.sh debug . x y\r\necho y >> state/tasks.md'
expect 2 $'bash record.sh debug . x y\rcp\tx\treports/x.md'
expect 2 'bash record.sh debug . x y || rm reports/x.md'
expect 2 'bash record.sh debug . x y | tee reports/x.md'
expect 2 'echo record.sh > state/tasks.md'
expect 2 'echo orca.sh; echo y > state/tasks.md'
expect 2 'echo "y" 2>/dev/null > "reports/project logs/a.log"'
expect 2 'bash -c "echo /path/record.sh" > state/tasks.md'
expect 2 "echo y > 'reports/project; log.md'"
expect 2 'tEe -Append "reports/project logs/a.log"' PowerShell
expect 2 'Out-File -FilePath reports\x.md' PowerShell
expect 2 'SET-CONTENT -LiteralPath "reports\x.md" x' PowerShell
expect 2 'Add-Content -Path:state\tasks.md x' PowerShell
expect 2 'Remove-Item -LiteralPath reports\x.md' PowerShell
expect 2 'Move-Item -Path reports\x.md -Destination tmp' PowerShell
expect 2 'Copy-Item -Destination reports\x.md -Path tmp' PowerShell
expect 2 $'Set-Content \x60\n-LiteralPath reports\\x.md x' PowerShell
expect 2 'sed -i.bak "s/x/y/" state/tasks.md'
expect 0 'cp state/tasks.md tmp'
expect 0 'Copy-Item -Path reports\x.md -Destination tmp' PowerShell
expect 0 'Set-Content -LiteralPath tmp -Value "reports\x.md"' PowerShell
expect 0 'echo "rm reports/x.md; echo y > state/tasks.md"'
expect 0 'echo "literal \n; rm reports/x.md"'
expect 0 'echo "reports/x.md" > other.md'
expect 0 $'bash record.sh decision . a t me yes <<EOF\nrm reports/x.md\nEOF'
expect 2 $'bash record.sh decision . a t me yes <<EOF\nbody\nEOF\nrm reports/x.md'
expect 2 'cp x reports/x.md < input.txt'

echo 'Record guard tests passed'
