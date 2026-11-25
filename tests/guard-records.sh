#!/usr/bin/env bash
set -eu

guard=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)/guard-records.sh
combined=${guard%/*}/guard.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
workspace="$scratch/workspace; with spaces"
mkdir -p "$workspace/state/pending-records.d" "$workspace/reports/tasks/a" "$scratch/outside/state" "$scratch/outside/reports"
touch "$workspace/.orchestrator.json" "$workspace/state/tasks.md" "$workspace/state/focus.md" "$scratch/outside/reports/index.md"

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
  local expected=$1 value=$2 tool=${3:-Bash} key=${4:-command} cwd=${5:-$workspace} script actual output
  for script in "$guard" "$combined"; do
    actual=0
    output=$(printf '{"tool_name":"%s","cwd":%s,"tool_input":{"%s":%s}}\r\n' \
      "$tool" "$(json_string "$cwd")" "$key" "$(json_string "$value")" | bash "$script" 2>&1) || actual=$?
    if [ "$actual" != "$expected" ]; then
      printf '%s expected exit %s, got %s for %q (%s)\n' "$script" "$expected" "$actual" "$value" "$output" >&2
      exit 1
    fi
  done
}

expect 2 'state/tasks.md' Edit file_path
expect 2 'state/tasks.md' Write file_path
expect 2 'state/tasks.md' MultiEdit file_path
expect 0 'state/sessions.md' Write file_path
expect 0 "$scratch/outside/state/tasks.md" Edit file_path
expect 0 'state/focus.md' Edit file_path
expect 0 'echo x > state/focus.md'
expect 0 'cp a reports/tasks/T1/closing.md'
expect 0 'cp a state/decisions.md'
expect 0 'rm reports/x.md'
expect 0 'echo x > reports/index.md' Bash command "$scratch/outside"
expect 0 'cp a ../outside/reports/index.md'
expect 2 "cp a '../${workspace##*/}/reports/index.md'"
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

expect 2 'cp x state/tasks.md'
expect 2 '/bin/cp x reports/decisions.md'
expect 2 'rm reports/index.md'
expect 2 'bash record.sh decision . a t me yes && echo y > state/tasks.md'
expect 2 $'bash record.sh debug . x y\r\necho y >> state/tasks.md'
expect 2 $'bash record.sh debug . x y\rcp\tx\treports/index.md'
expect 2 'bash record.sh debug . x y || rm reports/index.md'
expect 2 'bash record.sh debug . x y | tee reports/index.md'
expect 2 'echo record.sh > state/tasks.md'
expect 2 'echo orca.sh; echo y > state/tasks.md'
expect 2 "echo \"y\" 2>/dev/null > \"$workspace/reports/debug.log\""
expect 2 'bash -c "echo /path/record.sh" > state/tasks.md'
expect 2 "echo y > '$workspace/reports/debug.log'"
expect 2 "tEe -Append \"$workspace/reports/debug.log\"" PowerShell
expect 2 'Out-File -FilePath reports\index.md' PowerShell
expect 2 'SET-CONTENT -LiteralPath "reports\index.md" x' PowerShell
expect 2 'Add-Content -Path:state\tasks.md x' PowerShell
expect 2 'Remove-Item -LiteralPath reports\index.md' PowerShell
expect 2 'Move-Item -Path reports\index.md -Destination tmp' PowerShell
expect 2 'Copy-Item -Destination reports\index.md -Path tmp' PowerShell
expect 2 $'Set-Content \x60\n-LiteralPath reports\\index.md x' PowerShell
expect 2 'sed -i.bak "s/x/y/" state/tasks.md'
expect 0 'cp state/tasks.md tmp'
expect 0 'Copy-Item -Path reports\index.md -Destination tmp' PowerShell
expect 0 'Set-Content -LiteralPath tmp -Value "reports\index.md"' PowerShell
expect 0 'echo "rm reports/index.md; echo y > state/tasks.md"'
expect 0 'echo "literal \n; rm reports/index.md"'
expect 0 'echo "reports/index.md" > other.md'
expect 0 $'bash record.sh decision . a t me yes <<EOF\nrm reports/index.md\nEOF'
expect 2 $'bash record.sh decision . a t me yes <<EOF\nbody\nEOF\nrm reports/index.md'
expect 2 'cp x reports/index.md < input.txt'

# A stalled hook input must fail open, even if it contains a command we would refuse.
for script in "$guard" "$combined"; do
  bash "$script" < <(
    printf '{"tool_name":"Bash","cwd":%s,"tool_input":{"command":"rm reports/index.md"}}\n' "$(json_string "$workspace")"
    sleep 7
  )
done

echo 'Record guard tests passed'
