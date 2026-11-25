#!/usr/bin/env bash
# Run with bash tests/templates.sh. Renders the settings templates from a copy of the skill whose
# path has a space; stubbed orca, no network.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d); trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home"; mkdir -p "$TMPDIR" "$HOME"
mkdir -p "$scratch/bin"; printf '%s\n' '#!/usr/bin/env bash' 'echo "$*" >> "'"$scratch"'/orca.log"' 'exit 0' > "$scratch/bin/orca"
export PATH="$scratch/bin:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fail() { echo "FAIL: $*" >&2; exit 1; }
sk="$scratch/my skills/orchestrator"; mkdir -p "$sk"; cp -r "$repo/.claude/skills/orchestrator/." "$sk/"
ws="$scratch/my workspace"; mkdir -p "$ws"
skf=$(cd "$sk" && (cygpath -m "$PWD" 2>/dev/null || pwd))

check() { # check <Claude settings file>
  f=$1
  grep -q -E '<skill folder>|<bash>|<workspace' "$f" && fail "placeholder left in $f"
  if command -v jq >/dev/null 2>&1; then jq -e . "$f" >/dev/null || fail "$f is not valid JSON"
  else
    [ $(( $(grep -o '[^\]"' "$f" | wc -l) % 2 )) -eq 0 ] || fail "unbalanced quotes in $f"
  fi
  grep '"command": "[^"]' "$f" | grep -q -v '"command": "\\"' && fail "a command in $f does not start with the quoted bash path"
  grep -q "$skf/scripts/" "$f" || fail "$f does not point at the skill copy $skf"
  grep -q 'bash' "$f" || fail "no bash path in $f"
  [ "$(grep -cF '/scripts/guard.sh' "$f")" = 1 ] || fail "$f does not have a single guard hook"
}
bash "$sk/scripts/render.sh" "$sk/templates/claude-settings.json" "$scratch/a.json" "$ws"; check "$scratch/a.json"
bash "$sk/scripts/render.sh" "$sk/templates/bot-claude-settings.json" "$scratch/b.json" "$ws"; check "$scratch/b.json"
grep -q 'reload\.sh.*--summary' "$scratch/b.json" || fail "bot reload has no summary flag"
if grep -q 'reload\.sh.*--summary' "$scratch/a.json"; then fail "folder reload uses summary mode"; fi
grep -q 'my workspace' "$scratch/b.json" || fail "workspace not substituted"
grep -q '/scripts/guard\.sh.*my workspace' "$scratch/b.json" || fail "guard workspace not substituted"
bash "$sk/scripts/render.sh" "$sk/templates/bot-claude-settings.json" "$scratch/c.json" 2>/dev/null && fail "render.sh accepted a missing workspace"

if grep -nE 'guard-cd|guard-records' "$sk/templates/"*-hooks.json "$sk/templates/"*-settings.json; then
  fail "a hook template still uses a legacy guard"
fi
if grep -rn '\$HOME/.claude/skills' "$repo/.claude/skills/orchestrator"; then fail "\$HOME/.claude/skills is still hard-coded"; fi

# create-sub.sh renders the sub's settings from the skill copy
ws2="$scratch/ws2"; mkdir -p "$ws2/subs" "$scratch/proj"
printf '{"level":"super","language":"en","projects":[],"agents":{}}\n' > "$ws2/.orchestrator.json"
git -C "$scratch/proj" init -q 2>/dev/null || true
bash "$sk/scripts/create-sub.sh" "$ws2" demo "$scratch/proj" --no-icon --no-register || fail "create-sub.sh failed"
s="$ws2/subs/demo/.claude/settings.json"; [ -f "$s" ] || fail "no sub settings"
check "$s"
c="$ws2/subs/demo/.codex/hooks.json"; [ -f "$c" ] || fail "no sub Codex hooks"
for command_key in command commandWindows; do
  count=$(grep -F "\"$command_key\":" "$c" | grep -cF 'codex-hook.sh\" guard"')
  [ "$count" = 1 ] || fail "expected one Codex guard for $command_key"
done
echo "templates ok"
