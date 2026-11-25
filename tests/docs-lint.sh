#!/usr/bin/env bash
# Run with bash tests/docs-lint.sh. Static checks on the skill's docs; no network, no Orca.
set -u
root=$(cd "$(dirname "$0")/../.claude/skills/orchestrator" && pwd)
fail=0
bad() { echo "FAIL: $*"; fail=$((fail + 1)); }

# 1. No stray file named --json or starting with "-".
while IFS= read -r f; do bad "stray file: $f"; done < <(find "$root" -name '-*')

# 2. Code lines (orca / bash / git) must not hold an unquoted <...> or {...} placeholder.
while IFS= read -r f; do
  rel=${f#"$root"/}
  awk -v rel="$rel" '
    { sub(/\r$/, "") }
    /^[ \t]*(orca|bash|git) / {
      line = $0
      gsub(/"[^"]*"/, "", line)
      if (line ~ /<[A-Za-z][^>]*>/ || line ~ /\{[^}]*\}/) { printf "FAIL: unquoted placeholder %s:%d: %s\n", rel, NR, $0; n++ }
    }
    END { exit n ? 1 : 0 }' "$f" || fail=$((fail + 1))
done < <(find "$root" -name '*.md' -not -path '*/templates/*')

# 3. Only communication.md may use --chat to reach a sub.
while IFS= read -r hit; do bad "--chat outside communication.md: $hit"; done \
  < <(grep -rn --include='*.md' -e '--chat' "$root" | grep -v '/references/communication.md:')

[ "$fail" = 0 ] && echo "docs-lint: all checks passed" || { echo "docs-lint: $fail check(s) failed"; exit 1; }
