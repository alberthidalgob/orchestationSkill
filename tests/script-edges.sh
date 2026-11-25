#!/usr/bin/env bash
# Run with bash tests/script-edges.sh.
set -eu
cd "$(dirname "$0")/.."
scripts="$PWD/.claude/skills/orchestrator/scripts"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
ws="$scratch/my workspace"
mkdir -p "$scratch/bin" "$ws/state" "$scratch/tmp"
export PATH="$scratch/bin:$PATH" TMPDIR="$scratch/tmp"
printf '%s\n' '#!/usr/bin/env bash' 'exit 99' > "$scratch/bin/orca"
chmod +x "$scratch/bin/orca"
fail() { echo "FAIL: $*" >&2; exit 1; }

printf '\357\273\277%s\r\n' '{"name":"BOM input","nested":[true]}' > "$scratch/bom.json"
awk -f "$scripts/json-fields.awk" "$scratch/bom.json" > "$scratch/fields"
printf '\t{\t\n/name\tstring\tBOM input\n/nested\t[\t\n/nested/0\tliteral\ttrue\n' > "$scratch/expected"
cmp -s "$scratch/fields" "$scratch/expected" || fail "BOM input did not produce the expected fields"

printf '%s\n' '{"name":"sender","blind":"instructed","tests":{"test_paths":["tests/check.sh"],"test_docs":[{"path":"private.md"}]}}' > "$ws/.orchestrator.json"
spec() { bash "$scripts/spec.sh" "$1" "$ws" demo; }
code=$(spec review-code)
tests=$(spec review-tests)
neutral=$(spec review)
if command -v cygpath >/dev/null 2>&1; then
  expected_rules=$(cygpath -m "$scripts/../references/code-rules.md")
else
  expected_rules="$(cd "$scripts/../references" && pwd)/code-rules.md"
fi
[[ "$code" == *"$expected_rules"* ]] || fail "code review received a non-native code-rules path"
for path in tests/check.sh private.md; do
  [[ "$code" == *"Restricted on the code side: $path"* ]] || fail "code review did not restrict $path"
done
[[ "$tests" == *'Read only the listed behavior documents'* && "$tests" != *'Restricted on the code side'* ]] ||
  fail "tests review received code-side restrictions"
[[ "$neutral" == *'Take the side under review'* && "$neutral" != *'Restricted on the code side'* ]] ||
  fail "legacy review preselected the code side"

printf '%s\n' one two three four > "$scratch/build.log"
out=$(cd "$ws" && bash "$scripts/squeeze.sh" "$scratch/build.log" --max 2)
full=${out##*'squeeze: full output: '}
[[ "$full" == "$TMPDIR/orchestrator-out/"* && ! -e "$ws/state/out" ]] ||
  fail "squeeze saved a default log in the workspace"
cmp -s "$full" "$scratch/build.log" || fail "default full output was lost"
out=$(cd "$ws" && bash "$scripts/squeeze.sh" "$scratch/build.log" --max 2 --out 'my logs')
full=${out##*'squeeze: full output: '}
[[ "$full" == 'my logs/'* ]] && cmp -s "$ws/$full" "$scratch/build.log" ||
  fail "squeeze did not honor an explicit output folder"
echo "script BOM, native paths, review phases and log destinations ok"
