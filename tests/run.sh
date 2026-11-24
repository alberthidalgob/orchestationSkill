#!/usr/bin/env bash
# Run with bash tests/run.sh: every test in tests/, each in its own bash, with its result.
# Exit 1 if any failed. Deterministic: stubs only, no network.
cd "$(dirname "$0")" || exit 1
failed=0
for t in *.sh; do
  [ "$t" = run.sh ] && continue
  if out=$(bash "$t" 2>&1); then echo "PASS $t: $(printf '%s\n' "$out" | tail -1)"
  else failed=$((failed + 1)); echo "FAIL $t"; printf '%s\n' "$out" | tail -20 | sed 's/^/  /'; fi
done
[ "$failed" = 0 ] && echo "all tests passed" || { echo "$failed test file(s) failed"; exit 1; }
