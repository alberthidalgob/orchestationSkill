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
spec() { local kind=$1; shift; bash "$scripts/spec.sh" "$kind" "$ws" demo "$@"; }
spec generic | grep -Fxq '**To** generic worker' || fail "default spec receiver changed"
spec generic --to 'sub savings' --out "$scratch/sub spec.md"
grep -Fxq '**To** sub savings' "$scratch/sub spec.md" || fail "custom spec receiver was not written"
if spec generic --to >/dev/null 2>&1; then fail "spec accepted --to without a receiver"; fi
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

# review.sh reads only the top-level review block, in either key order.
rv="$scratch/rv"; mkdir -p "$rv/sup/sub" "$rv/sup/sub2"
printf '%s\n' '{"level":"super","agents":{"review":{"agent":"codex","enabled":true,"phases":["x"]}},"review":{"enabled":false,"phases":["spec"]}}' > "$rv/sup/.orchestrator.json"
printf '%s\n' '{"level":"sub"}' > "$rv/sup/sub/.orchestrator.json"
bash "$scripts/review.sh" "$rv/sup/sub" spec >/dev/null && fail "review.enabled false in the example shape was ignored"
printf '%s\n' '{"review":{"phases":["spec"],"enabled":false},"level":"super"}' > "$rv/sup/.orchestrator.json"
bash "$scripts/review.sh" "$rv/sup/sub" spec >/dev/null && fail "review.enabled false with phases first was ignored"
printf '%s\n' '{"agents":{"review":{"enabled":false,"phases":[]}},"level":"super"}' > "$rv/sup/.orchestrator.json"
[ "$(bash "$scripts/review.sh" "$rv/sup/sub" code)" = on ] || fail "nested agents.review was read as the review block"
printf '%s\n' '{"level":"super","review":{"enabled":true,"phases":["spec"]}}' > "$rv/sup/.orchestrator.json"
[ "$(bash "$scripts/review.sh" "$rv/sup/sub" spec)" = on ] || fail "super phase list not used"
bash "$scripts/review.sh" "$rv/sup/sub" code >/dev/null && fail "phase outside the super's list was on"
printf '%s\n' '{"level":"sub","review":{"phases":[]}}' > "$rv/sup/sub/.orchestrator.json"
bash "$scripts/review.sh" "$rv/sup/sub" spec >/dev/null && fail "explicit empty phases was not off"
printf '%s\n' '{"level":"sub","review":{"enabled":true}}' > "$rv/sup/sub2/.orchestrator.json"
printf '%s\n' '{"level":"super","review":{"enabled":false}}' > "$rv/sup/.orchestrator.json"
[ "$(bash "$scripts/review.sh" "$rv/sup/sub2" code)" = on ] || fail "sub enabled did not win over the super"
echo "script BOM, native paths, review phases and log destinations ok"
