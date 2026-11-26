#!/usr/bin/env bash
set -eu
skill=$(cd "$(dirname "$0")/../.claude/skills/orchestrator" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# Stub discovery even on Windows where /usr/bin already has both tools.
printf '%s\n' \
  'command() {' \
  '  if [ "$*" = "-v bash" ]; then printf "%s\n" "/stub/git/bin/bash"; else builtin command "$@"; fi' \
  '}' \
  'cygpath() {' \
  '  [ "$#" = 2 ] && [ "$1" = -w ] && [ "$2" = /stub/git/bin/bash ] && [ "${STUB_NO_CYGPATH:-0}" = 0 ] || return 1' \
  '  printf "%s\r\n" "D:\Apps & Tools\Git\bin\bash.exe"' \
  '}' > "$scratch/discovery"
render() {
  BASH_ENV="$scratch/discovery" "$BASH" "$skill/scripts/render.sh" \
    "$skill/templates/$1" "$scratch/rendered.json" "${@:2}"
  awk -f "$skill/scripts/json-fields.awk" "$scratch/rendered.json" > /dev/null
  if grep -Eq '<(skill folder|bash|windows bash|workspace[^>]*)>' "$scratch/rendered.json"; then
    fail "placeholder left in $1"
  fi
}

for template in claude-settings.json bot-claude-settings.json agy-hooks.json codex-hooks.json; do
  render "$template" 'D:/my workspace'
  grep -Fq '\"D:/Apps & Tools/Git/bin/bash.exe\"' "$scratch/rendered.json" ||
    fail "resolved Git Bash path missing from $template"
done
grep -Fq 'reload \"D:/my workspace\"' "$scratch/rendered.json" || fail "Codex workspace argument was lost"
STUB_NO_CYGPATH=1 render codex-hooks.json
grep -Fq '\"C:/Program Files/Git/usr/bin/bash.exe\"' "$scratch/rendered.json" ||
  fail "fallback Git Bash path missing"

echo 'Hook render tests passed'
