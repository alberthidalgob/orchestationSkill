#!/usr/bin/env bash
# Run with bash tests/pile-close.sh. pile.sh close: closes open items in the pile log, and
# names the argument order when the item ID comes before the outcome. Scratch folders, a stubbed Orca.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/bin"
printf '%s\n' '#!/usr/bin/env bash' 'exit 99' > "$scratch/bin/orca"
chmod +x "$scratch/bin/orca"
export PATH="$scratch/bin:$PATH"

fail() { echo "FAIL: $*" >&2; exit 1; }
pile() { bash "$scripts/pile.sh" "$@"; }
ws="$scratch/my workspace"
mkdir -p "$ws/subs/sub-a"
printf '%s\n' '{"level":"super","name":"super","projects":[]}' > "$ws/.orchestrator.json"
a=$(printf 'first\n' | pile add "$ws/subs/sub-a" t1 report -)
b=$(printf 'second\n' | pile add "$ws/subs/sub-a" t1 question waiting)
snapshot() { (cd "$ws" && find . -type f | sort && find . -type f -exec cat {} +) | cksum; }

# The item ID first: the order is named and nothing changes.
before=$(snapshot)
if err=$(pile close "$ws" "$a" "done" 2>&1); then fail "close accepted the ID first"; fi
[ "$err" = 'pile.sh: the outcome comes before the item IDs: close <workspace> "<outcome>" <item ID>...' ] ||
  fail "wrong message: $err"
[ "$before" = "$(snapshot)" ] || fail "close with the ID first changed the pile"
[ "$(pile list "$ws" | grep -c 'P-')" -eq 2 ] || fail "items closed by the wrong call"

# An unknown ID still says it is not open.
if err=$(pile close "$ws" "done" P-nope-001 2>&1); then fail "close accepted an unknown ID"; fi
[[ "$err" == *'P-nope-001 is not an open item'* ]] || fail "wrong message for an unknown ID: $err"

# The right order closes the items.
pile close "$ws" "answered" "$a" "$b" > /dev/null || fail "close in the right order failed"
grep -q "^- $a · .* · answered$" "$ws/reports/pile-log.md" || fail "no log line for $a"
grep -q "^- $b · .* · answered$" "$ws/reports/pile-log.md" || fail "no log line for $b"
out=$(pile list "$ws"); [[ "$out" != *P-* ]] || fail "items still open after close: $out"

echo "pile close ok"
