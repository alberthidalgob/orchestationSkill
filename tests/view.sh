#!/usr/bin/env bash
# Run with bash tests/view.sh. Only temporary Markdown documents are used.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
doc="$scratch/mixed document.md"

printf '%s\r\n' 'Intro stays private.' '# Tests' 'secret preface' '~~~md' '## Behavior [v1]' \
  'fake fenced heading' '~~~' '<!--' '## Behavior [v1]' 'fake commented heading' '-->' \
  '  ## Behavior [v1] ###' 'Description from the original.' \
  '````md' '### Fenced Markdown' '```' '## Still fenced' '````' '### Tests in behavior' \
  'secret cases' '### Supported inputs' 'Numbers with spaces.' '' 'Hidden Setext' '------' \
  'secret result' '' 'Behavior summary' '================' 'The final behavior note.' > "$doc"
printf '%s\n' '  ## Behavior [v1] ###' 'Description from the original.' '````md' \
  '### Fenced Markdown' '```' '## Still fenced' '````' '### Supported inputs' 'Numbers with spaces.' \
  '' 'Behavior summary' '================' 'The final behavior note.' > "$scratch/want"
bash "$scripts/view.sh" "$doc" 'Behavior summary' 'Behavior [v1]' 'Supported inputs' > "$scratch/view"
cmp -s "$scratch/want" "$scratch/view" || fail "wrong view: $(cat "$scratch/view")"

printf '%s\n' '  ## Behavior [v1] ###' 'Description from the original.' '````md' \
  '### Fenced Markdown' '```' '## Still fenced' '````' > "$scratch/want"
bash "$scripts/view.sh" "$doc" 'Behavior [v1]' > "$scratch/view"
cmp -s "$scratch/want" "$scratch/view" || fail 'selecting a parent exposed an unlisted child'

if bash "$scripts/view.sh" "$doc" 'Behavior [v1]' 'Behavior' > "$scratch/view" 2> "$scratch/err"; then
  fail 'a partial title was accepted'
fi
[ ! -s "$scratch/view" ] || fail 'a missing title printed a partial view'
grep -Fxq 'view.sh: missing heading: Behavior' "$scratch/err" || fail 'missing title was not identified'

printf '%s\n' '## Behavior [v1]' 'another section with the same title' >> "$doc"
if bash "$scripts/view.sh" "$doc" 'Behavior [v1]' > "$scratch/view" 2> "$scratch/err"; then
  fail 'an ambiguous title was accepted'
fi
[ ! -s "$scratch/view" ] || fail 'an ambiguous title printed a view'
grep -Fxq 'view.sh: ambiguous heading: Behavior [v1]' "$scratch/err" || fail 'ambiguous title was not identified'

{ printf '\357\273\277'; printf '%s\n' '# Behavior' '```bad`info' '## Tests' 'secret cases'; } > "$doc"
printf '%s\n' '# Behavior' '```bad`info' > "$scratch/want"
bash "$scripts/view.sh" "$doc" Behavior > "$scratch/view"
cmp -s "$scratch/want" "$scratch/view" || fail 'an invalid fence hid a heading boundary'

echo 'View tests passed'
