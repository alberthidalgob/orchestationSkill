#!/usr/bin/env bash
set -eu

guard=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)/guard-cd.sh
combined=${guard%/*}/guard.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home"
unset CLAUDE_PROJECT_DIR
workspace="$scratch/workspace"
mkdir -p "$workspace/own/nested" "$workspace/subs/a" "$scratch/outside" "$HOME"
touch "$workspace/.orchestrator.json" "$workspace/subs/a/.orchestrator.json"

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
  local expected=$1 command=$2 tool=${3:-Bash} cwd=${4:-$workspace} script actual output
  local args=()
  if [ "$#" -ge 5 ]; then args=("$5"); fi
  for script in "$guard" "$combined"; do
    actual=0
    output=$(printf '{"tool_name":"%s","cwd":%s,"tool_input":{"command":%s}}\r\n' \
      "$tool" "$(json_string "$cwd")" "$(json_string "$command")" | bash "$script" "${args[@]}" 2>&1) || actual=$?
    if [ "$actual" != "$expected" ]; then
      printf '%s expected exit %s, got %s for %q (%s)\n' "$script" "$expected" "$actual" "$command" "$output" >&2
      exit 1
    fi
  done
}

expect 2 'cd subs/a'
expect 2 'cd "subs/a"'
expect 2 "cd 'subs/a'"
expect 2 'pushd subs/a'
expect 2 'echo ok; cd subs/a'
expect 2 'echo ok && cd subs/a'
expect 2 'echo ok || cd subs/a'
expect 2 'echo ok | cd subs/a'
expect 2 '( cd subs/a )'
expect 2 'cd ../..' Bash "$workspace/subs/a"
expect 2 'Set-Location -Path "subs/a"' PowerShell
expect 2 'sl -LiteralPath subs\a' PowerShell
expect 2 'chdir subs/a' PowerShell
expect 0 'echo cd subs/a'
expect 0 'cd'
expect 0 'cd own/nested'
expect 0 'cd ..' Bash "$workspace/own"
expect 0 'cd missing'
expect 0 "cd '$workspace/subs/a'" Bash "$scratch/outside"
expect 2 "cd '$workspace/subs/a'" Bash "$scratch/outside" "$workspace"
expect 0 'echo ok'

mkdir -p "$scratch/My Workspace/subs/a"
touch "$scratch/My Workspace/.orchestrator.json"
quoted_target=$(cd "$scratch/My Workspace/subs/a" && { pwd -W 2>/dev/null || pwd; })
expect 2 "cd \"$quoted_target\""
expect 2 "cd '$quoted_target'"
expect 0 "cd \"$quoted_target\"" Bash "$scratch/My Workspace"
expect 2 $'cd own\ncd ../..'
expect 2 $'echo x\r\ncd ..'
expect 2 $'echo x\rcd ..'
expect 2 $'cd\t..'
expect 2 $'cd \\\n..'
expect 2 '{ cd /tmp; }'
expect 2 'if cd /tmp; then'
expect 2 'do cd /tmp'
expect 2 'builtin cd /tmp'
expect 2 'cd -- /tmp'
expect 2 "Push-Location -Path \"$quoted_target\"" PowerShell
expect 2 $'echo ok\ncd subs/a'
expect 2 '{ cd subs/a; }'
expect 2 'if cd subs/a; then :; fi'
expect 2 'builtin cd subs/a'
expect 2 'cd -- subs/a'
expect 2 'Push-Location subs/a' PowerShell
expect 2 'pushd subs/a' PowerShell
expect 2 'Set-Location subs/a' PowerShell
expect 2 'PuShD subs/a' PowerShell
expect 2 '! cd subs/a'
expect 2 'command -- cd subs/a'
expect 0 'command -v cd subs/a'
expect 0 'builtin cd -- own/nested'
expect 0 'Push-Location own/nested' PowerShell
expect 0 'Write-Output "Push-Location subs/a"' PowerShell
windows_target=${quoted_target//\//\\}
expect 2 "Set-Location \"$windows_target\"" PowerShell
windows_workspace=$(cd "$workspace" && { pwd -W 2>/dev/null || pwd; })
expect 2 "Set-Location ${windows_workspace//\//\\}\\subs\\a" PowerShell
expect 2 'sEt-LoCaTiOn -LiTeRaLpAtH subs\a' PowerShell
expect 2 $'Set-Location \x60\n-Path ..' PowerShell
expect 2 "cHdIr -Path:\"$quoted_target\"" PowerShell
expect 2 "cd \"$(dirname -- "$guard")/..\""
expect 2 'cd ~/.claude/skills/orchestrator'
expect 2 'cd ~/.claude/skills/orchestrator' Bash "$scratch/outside"
expect 2 'echo ok && cd ..'
expect 0 'echo "literal \n; cd .."'
mkdir -p "$workspace/own/with;space & punctuation"
expect 0 'cd "own/with;space & punctuation"'
expect 0 $'cat <<EOF\ncd ..\nEOF'
expect 0 $'cat <<EOF \\\nEOF\ncd ..\nEOF'
expect 2 $'cat <<EOF \\\nEOF\ncd ..\nEOF\ncd subs/a'
expect 2 $'cat <<\\EOF\ncd ..\nEOF\ncd subs/a'
expect 2 $'cat <<\'EOF\' <<-TWO\ncd ..\nEOF\n\tcd ..\n\tTWO\ncd subs/a'
expect 0 "printf '%s' \$'It\\'s text; cd ..; #'"
expect 2 "printf '%s' \$'It\\'s text; cd ..; #'; cd subs/a"
expect 0 $'Write-Output @\'\n\'; cd ..; #\n\'@' PowerShell
expect 2 $'Write-Output @"\n"; cd ..; #\n"@; cd subs/a' PowerShell

echo 'Directory guard tests passed'
