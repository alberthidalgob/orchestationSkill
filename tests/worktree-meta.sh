#!/usr/bin/env bash
# Check worktree comments with a stub Orca and a temporary super workspace.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
workspace="$scratch/super workspace"
sub="$workspace/subs/auth project"
missing="$workspace/subs/no worktree"
export ORCA_LOG="$scratch/calls" ORCA_COMMENT="$scratch/comment" TMPDIR="$scratch/tmp"
export PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin" "$TMPDIR" "$workspace/state" "$sub/state" "$missing"
printf '%s\r\n' '{"level":"super"}' > "$workspace/.orchestrator.json"
printf '%s\r\n' '{' '  "level": "sub",' '  "name": "auth",' '  "projects": [{"name": "Auth"}]' '}' > "$sub/.orchestrator.json"
printf '%s\n' '{"level":"sub","name":"unregistered"}' > "$missing/.orchestrator.json"
printf '%s\r\n' '- Task: 2026-11-25-login · projects: Auth · since noon' > "$workspace/state/focus.md"
printf '%s\r\n' '| 2026-11-25-login | Log in | Auth | active |' > "$sub/state/tasks.md"
printf '%s\n' 'existing comment' > "$ORCA_COMMENT"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
command=$1; action=$2; shift 2
[[ "$command" = worktree && "$1" = --worktree ]] || exit 99
selector=$2; shift 2
printf '%s\t%s\n' "$action" "$selector" >> "$ORCA_LOG"
case "$action:$selector" in
  'show:'*'/no worktree') printf '%s\n' '{"ok":false,"error":{"code":"selector_not_found"}}'; exit 1 ;;
  'show:'*'/auth project')
    printf '{"ok":true,"result":{"worktree":{"comment":"%s"}}}\r\n' "$(cat "$ORCA_COMMENT")" ;;
  'set:'*'/auth project')
    [[ "$1" = --comment && "$3" = --environment && "$4" = local ]] || exit 99
    printf '%s\n' "$2" > "$ORCA_COMMENT"
    printf '%s\n' '{"ok":true}' ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
run() { bash "$scripts/worktree-meta.sh" "$workspace" 2> "$scratch/stderr"; }

run || fail 'metadata helper failed the caller'
[ ! -s "$scratch/stderr" ] || fail "unexpected warning: $(cat "$scratch/stderr")"
[ "$(cat "$ORCA_COMMENT")" = 'sub auth │ ● in focus │ tasks: 1' ] || fail "wrong comment text: $(cat "$ORCA_COMMENT")"
[ "$(grep -c '^set' "$ORCA_LOG")" = 1 ] || fail 'expected exactly one update'
grep -q '^show.*no worktree' "$ORCA_LOG" || fail 'missing sub did not get looked up'
[ ! -f "$sub/state/.statusline.cache" ] || fail 'helper wrote a statusline cache'

: > "$ORCA_LOG"
run || fail 'second run failed the caller'
! grep -q '^set' "$ORCA_LOG" || fail 'unchanged comment was set again'
[ ! -s "$scratch/stderr" ] || fail "unexpected warning: $(cat "$scratch/stderr")"

printf '%s\r\n' '{"level":"super","debug":true}' > "$workspace/.orchestrator.json"
printf '%s\n' 'different comment' > "$ORCA_COMMENT"
run || fail 'debug run failed the caller'
bash "$scripts/record.sh" --no-commit flush "$workspace" >/dev/null || fail 'could not flush debug records'
grep -Fq 'orca worktree show --worktree path:' "$workspace/reports/debug.log" || fail 'worktree lookup was not logged'
grep -Fq -- '--comment sub auth │ ● in focus │ tasks: 1' "$workspace/reports/debug.log" || fail 'worktree comment update was not logged'

bash "$scripts/worktree-meta.sh" "$missing" 2> "$scratch/stderr" || fail 'bad workspace failed the caller'
grep -q 'not a super workspace' "$scratch/stderr" || fail 'bad workspace had no warning'
echo 'worktree metadata comments ok'
