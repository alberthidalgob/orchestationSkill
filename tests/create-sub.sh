#!/usr/bin/env bash
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" PATH="$scratch/bin:$PATH" ORCA_CALLS="$scratch/calls"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
ws="$scratch/super with spaces"
project="$scratch/project with spaces"
sub="$ws/subs/demo"
mkdir -p "$TMPDIR" "$scratch/bin" "$ws" "$project"
printf '%s\r\n' '{"level":"super","language":{"conversation":"Spanish, } \"quoted\""},"limits":{"parallel_workers":2},"tiers":{"codex":[1,2]},"agents":{"review":{"agent":"codex"}},"review":{"enabled":false,"phases":["test"]},"debug":true,"short_path":false}' > "$ws/.orchestrator.json"
git -C "$ws" init -q
git -C "$ws" add .orchestrator.json
git -C "$ws" commit -qm initial

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
set -eu
[ "${MSYS_NO_PATHCONV:-}" = 1 ] || exit 98
printf '%s\n' "$*" >> "$ORCA_CALLS"
case "$1 $2" in
  'repo add')
    case "${ORCA_FAILURE:-}" in
      registration-cli) echo '{"ok":false,"error":{"message":"offline"}}'; exit 1 ;;
      registration-ok) echo '{"ok":false,"result":{"repo":{"id":"repo123"}}}' ;;
      registration-id) echo '{"ok":true,"id":"request456","result":{"repo":{}}}' ;;
      *) echo '{"ok":true,"id":"request456","result":{"repo":{"id":"repo123","details":{"id":"nested789"}}}}' ;;
    esac ;;
  'project setup-update')
    [ "$3" = --setup ] && [ "$4" = repo123 ] || exit 97
    case "${ORCA_FAILURE:-}" in
      setup-cli) echo '{"ok":false,"error":{"message":"setup refused"}}'; exit 1 ;;
      setup-ok) echo '{"ok":false,"error":{"message":"setup unchanged"}}' ;;
      *) echo '{"ok":true}' ;;
    esac ;;
  'repo show')
    [ "$3" = --repo ] && [ "$4" = id:repo123 ] || exit 97
    if [ "${ORCA_FAILURE:-}" = icon-metadata ]; then
      echo '{"ok":true,"result":{"repo":{"id":"repo123"}}}'
    else
      echo '{"ok":true,"result":{"repo":{"id":"repo123","repoIcon":{"type":"image","source":"file","label":"icon.png"}}}}'
    fi ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
create_sub() { bash "$scripts/create-sub.sh" "$ws" demo "$project" "$@"; }
field() { printf '%s\n' "$config" | awk -F '\t' -v key="$1" '$1 == key { print $3 }'; }
expect_failure() {
  local reason=$1 out
  shift
  if out=$(create_sub "$@" 2>&1); then fail "expected failure: $reason"; fi
  [[ "$out" == *"$reason"* ]] || fail "missing error '$reason': $out"
  [[ "$out" != *'Orca: registered as'* && "$out" != *'Next: fill'* ]] || fail "failure was presented as success"
}

create_sub --no-icon --no-register
for hook in .claude/settings.json .agents/hooks.json .codex/hooks.json; do
  [ -s "$sub/$hook" ] || fail "missing rendered hook $hook"
  if grep -Eq '<(skill folder|bash|windows bash|workspace[^>]*)>' "$sub/$hook"; then
    fail "placeholder left in $hook"
  fi
done
config=$(awk -f "$scripts/json-fields.awk" "$sub/.orchestrator.json")
[ "$(field /language/conversation)" = 'Spanish, } \"quoted\"' ] || fail "quoted delimiters changed the copied value"
[ "$(field /limits/parallel_workers)" = 2 ] && [ "$(field /tiers/codex/1)" = 2 ] || fail "limits or tiers were lost"
[ "$(field /debug)" = true ] || fail "debug setting was not inherited"
[ "$(field /short_path)" = false ] || fail "final minified short_path was not inherited"
[ "$(field /agents/review/agent)" = codex ] || fail "agents block was not inherited"
[ "$(field /review/enabled)" = false ] && [ "$(field /review/phases/0)" = test ] &&
  [ -z "$(field /review/phases/1)" ] || fail "inherited review was not kept instead of the default"
if bash "$scripts/review.sh" "$sub" test; then fail "nested agents.review shadowed the review setting"; fi

png="$scratch/selected icon.png"
printf '\211PNG\r\n\032\n' > "$png"
printf 'pending edit\n' >> "$sub/CONTEXT.md"
printf 'untracked\n' > "$sub/draft.txt"
printf 'staged\n' > "$sub/staged.txt"
git -C "$sub" add staged.txt
out=$(create_sub --icon "$png")
[[ "$out" == *'Orca: registered as "sub · demo" (repo123)'* ]] || fail "wrong repo ID or registration status"
[[ "$out" == *'Orca repoIcon: image/file (icon.png)'* ]] || fail "registration did not verify the icon"
[ "$(git -C "$sub" diff-tree --no-commit-id --name-only -r HEAD)" = icon.png ] || fail "rerun committed unrelated files"
[ "$(git -C "$sub" diff --cached --name-only)" = staged.txt ] || fail "rerun altered unrelated staged changes"
[ "$(git -C "$sub" diff --name-only)" = CONTEXT.md ] || fail "rerun staged an unrelated tracked edit"
[ "$(git -C "$sub" ls-files --others --exclude-standard)" = draft.txt ] || fail "rerun staged an unrelated untracked file"
bash "$scripts/record.sh" flush "$ws" > /dev/null
for command in 'repo add' 'project setup-update' 'repo show'; do
  grep -Fq "orca $command" "$ws/reports/debug.log" || fail "$command bypassed orca.sh"
done

printf 'invalid\n' > "$scratch/bad.png"
expect_failure '--icon must be a PNG' --icon "$scratch/bad.png"
printf '\211PNG\r\n\032\ndifferent\n' > "$scratch/different.png"
out=$(create_sub --icon "$scratch/different.png" 2>&1)
[[ "$out" == *'unverified (existing icon.png differs from the supplied PNG'* ]] || fail "different icon was reported as verified"
cmp -s "$png" "$sub/icon.png" || fail "rerun replaced existing icon"
out=$(ORCA_FAILURE=icon-metadata create_sub --no-icon)
[[ "$out" == *'expected image/file (icon.png); observed absent'* ]] || fail "missing icon metadata was reported as verified"

ORCA_FAILURE=registration-cli expect_failure 'registration failed' --no-icon
ORCA_FAILURE=registration-ok expect_failure 'registration failed' --no-icon
ORCA_FAILURE=registration-id expect_failure 'returned no repo ID' --no-icon
ORCA_FAILURE=setup-cli expect_failure 'setup-update failed for repo repo123' --no-icon
ORCA_FAILURE=setup-ok expect_failure 'setup-update failed for repo repo123' --no-icon

auto_sub() { bash "$scripts/create-sub.sh" "$ws" "$1" "$project" 'Project description' --icon auto --no-register; }
out=$(
  node() {
    [ "$1" != -e ] || return 0
    [[ "$1" == */gallery/pick-icon.mjs && "$2" == -- && "$3" == auto && "$4" == 'Project description' ]] || return 1
    printf '%s\r\n' "$PICKER_ICON"
  }
  export -f node
  export PICKER_ICON="$png"
  auto_sub auto
)
[[ "$out" == *"- Automatic icon: $png"* ]] || fail "automatic selection was not shown"
cmp -s "$png" "$ws/subs/auto/icon.png" || fail "chosen PNG was not staged"
git -C "$ws/subs/auto" cat-file -e HEAD:icon.png || fail "automatic icon was not committed"

if command -v node >/dev/null 2>&1; then
  picked=$(node "$scripts/../templates/gallery/pick-icon.mjs" -- with-gallery 'Project description')
  case "$OSTYPE" in msys*|cygwin*) picked=${picked//\\//} ;; esac
  auto_sub with-gallery >/dev/null
  cmp -s "${picked//$'\r'/}" "$ws/subs/with-gallery/icon.png" || fail "automatic selection did not use the shipped gallery"
fi

out=$(
  node() { [ "$1" = -e ]; }
  export -f node
  auto_sub picker-failed 2>&1
)
[[ "$out" == *'Icon selection pending: automatic icon picker failed'* ]] &&
  [ ! -e "$ws/subs/picker-failed/icon.png" ] || fail "picker failure did not leave the icon pending"

out=$(
  command() {
    if [ "$*" = '-v node' ]; then return 1; fi
    builtin command "$@"
  }
  export -f command
  auto_sub no-node 2>&1
)
[[ "$out" == *'Icon selection pending: automatic selection needs Node.js on PATH'* ]] &&
  [ ! -e "$ws/subs/no-node/icon.png" ] || fail "missing Node.js did not leave the icon pending"
echo "create-sub tests passed"
