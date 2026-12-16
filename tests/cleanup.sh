#!/usr/bin/env bash
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" PATH="$scratch/bin:$PATH"
export ORCA_CALLS="$scratch/calls" WORKERS="$scratch/workers"
mkdir -p "$scratch/bin" "$TMPDIR" "$scratch/sub/reports"
sub="$scratch/sub"
repo="$scratch/project with spaces"
git init -q -b main "$repo"
git -C "$repo" -c user.name=Test -c user.email=test@example.com commit -q --allow-empty -m initial
export REPO CANDIDATE KEEPER
REPO=$(git -C "$repo" rev-parse --show-toplevel)
KEEPER=$REPO
printf '{"level":"sub","projects":[{"path":"%s"}]}\n' "$REPO" > "$sub/.orchestrator.json"
printf '%s\n' '- timestamp · opened · ctx_done · task' > "$sub/reports/sessions-log.md"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$ORCA_CALLS"
case "$1 ${2:-}" in
  'orchestration worker-list')
    if [[ " $* " == *" --full "* ]]; then
      echo '{"ok":true,"result":{"scope":{"source":"all"},"workers":[],"page":{"hasMore":false}}}'
    else
      cat "$WORKERS"
    fi ;;
  'orchestration worker-release')
    [[ "$*" == *'--dispatch ctx_done'* ]] || exit 99
    sed -e 's/"reclaimable"/"released"/' -e 's/"live"/"exited"/' "$WORKERS" > "$WORKERS.next"
    mv "$WORKERS.next" "$WORKERS"
    echo '{"ok":true,"result":{"status":"released"}}' ;;
  'terminal list')
    echo '{"ok":true,"result":{"terminals":[],"truncated":false,"totalCount":0,"hostScope":{"hostIds":["local"]}}}' ;;
  'agent list')
    if [ "${CANDIDATE_CHAT:-}" = yes ]; then
      echo '{"ok":true,"result":{"truncated":false,"agents":[{"orcaSessionId":"id_chat","kind":"chat","state":"done"}],"hostScope":{"hostIds":["local"]}}}'; exit 0
    fi
    if [ "${INDEPENDENT_OPEN:-}" = yes ]; then
      echo '{"ok":true,"result":{"agents":[{"orcaSessionId":"id_sub","paneKey":"tab:leaf","kind":"terminal","state":"done"}]}}'
    else
      echo '{"ok":true,"result":{"truncated":false,"agents":[],"hostScope":{"hostIds":["local"]}}}'
    fi ;;
  'worktree show')
    main=false
    case "$4" in
      current|active|"path:$KEEPER") path=$KEEPER; name=keeper; main=true ;;
      "path:$CANDIDATE") path=$CANDIDATE; name=candidate ;;
      *) exit 99 ;;
    esac
    head=$(git -C "$path" rev-parse HEAD)
    branch=$(git -C "$path" symbolic-ref HEAD)
    printf '{"ok":true,"result":{"worktree":{"id":"repo::%s","path":"%s","repoId":"repo","address":{"worktree":"identity:wt2:local:%s"},"hostId":"local","isMainWorktree":%s,"head":"%s","branch":"%s"}}}\n' "$path" "$path" "$name" "$main" "$head" "$branch" ;;
  'worktree rm')
    path=${4#path:}
    if [ "$4" = identity:wt2:local:candidate ]; then path=$CANDIDATE; fi
    branch=$(git -C "$path" symbolic-ref --short HEAD)
    git -C "$REPO" worktree remove "$path"
    if [ "${5:-}" = --delete-branch ]; then git -C "$REPO" branch -d "$branch" >&2; fi
    echo '{"ok":true}' ;;
  'status --environment')
    capability=worktree.remove-branch-policy.v1
    if [ "${OLD_HOST:-}" = yes ]; then capability=unrelated.capability; fi
    printf '{"ok":true,"result":{"target":{"kind":"local"},"runtime":{"runtimeId":"test","reachable":true,"capabilities":["%s"]}}}\n' "$capability" ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
add_worktree() {
  edge="$scratch/$1 with spaces"
  git -C "$repo" worktree add -q -b "$1" "$edge"
  CANDIDATE=$(git -C "$edge" rev-parse --show-toplevel)
  printf '{"ok":true,"result":{"workers":[{"dispatchId":"ctx_done","terminal":"term_done","terminalState":"released","state":"succeeded","liveness":"exited","workspace":"repo::%s","host":"local"}]}}\n' "$CANDIDATE" > "$WORKERS"
}
cleanup() { bash "$scripts/cleanup.sh" "$sub" "$@"; }
exists_branch() { git -C "$repo" show-ref --verify --quiet "refs/heads/$1"; }

mkdir -p "$sub/state"
printf '%s\r\n' '- Identity: orca_session_id:id_sub' '- Kind: agent session (independent sub)' > "$sub/state/lock.md"
echo '{"ok":true,"result":{"workers":[]}}' > "$WORKERS"
out=$(INDEPENDENT_OPEN=yes cleanup --apply)
grep -Fxq 'independent session orca_session_id:id_sub: open' <<< "$out" || fail 'listed independent session was not reported open'
grep -Fq "agent list --json --worktree path:$(cd "$sub" && (pwd -W 2>/dev/null || pwd))" "$ORCA_CALLS" || fail 'independent liveness lookup was not scoped'
! grep -Eq 'worker-release|terminal close' "$ORCA_CALLS" || fail 'cleanup tried to close the independent session'
out=$(cleanup)
[[ "$out" != *'independent session orca_session_id:id_sub: open'* ]] || fail 'absent independent session reported open'

# Legacy sub locks still allow the worker-based cleanup below.
printf '%s\n' '- Identity: ctx_legacy' '- Kind: dispatch (sub)' > "$sub/state/lock.md"
add_worktree ordinary
mkdir -p "$edge/.claude"
printf '%s\n' '.claude/settings.local.json' >> "$repo/.git/info/exclude"
printf '{}\n' > "$edge/.claude/settings.local.json"
out=$(cleanup)
[[ "$out" == *"finished worktree $CANDIDATE (keep branch ordinary)"* ]] || fail "ignored settings blocked safe cleanup"
touch "$edge/untracked"
out=$(cleanup --apply)
[[ "$out" == *"?? untracked"* && -d "$edge" ]] || fail "non-ignored untracked file was treated as safe"
rm "$edge/untracked"
out=$(OLD_HOST=yes cleanup --apply)
[[ "$out" == *"no verified keep-branch policy"* && -d "$edge" ]] || fail "ordinary cleanup trusted an old Orca host"
if OLD_HOST=yes cleanup --apply --retain "$repo" -- "$edge" > "$scratch/error" 2>&1; then
  fail "retain cleanup trusted an old Orca host"
fi
grep -Fq 'no verified keep-branch policy' "$scratch/error" || fail "retain host gate gave no reason"
! grep -Fq 'worktree rm' "$ORCA_CALLS" || fail "unsafe host or untracked file allowed removal"
cleanup --apply
[ ! -e "$edge" ] && exists_branch ordinary || fail "ordinary cleanup failed to remove checkout and preserve its branch"
! grep -Fq -- '--delete-branch' "$ORCA_CALLS" || fail "ordinary cleanup asked Orca to delete a branch"

add_worktree chatdone
out=$(CANDIDATE_CHAT=yes cleanup --apply)
[[ "$out" == *"kept worktree $CANDIDATE"*"still listed"* && -d "$edge" ]] || fail "a listed done chat did not keep the checkout with a reason"
git -C "$repo" worktree remove "$edge"; git -C "$repo" branch -q -D chatdone

add_worktree missing
rm "$edge/.git"
rmdir "$edge"
out=$(cleanup)
[[ "$out" == *"prunable worktree $CANDIDATE"* ]] || fail "missing checkout was not listed as prunable"
git -C "$repo" worktree list --porcelain | grep -Fq 'prunable' || fail "preview altered Git metadata"
cleanup --apply
if git -C "$repo" worktree list --porcelain | grep -Fq "$CANDIDATE"; then fail "stale registration was not pruned"; fi
exists_branch missing || fail "pruning deleted a branch"

add_worktree afterrelease
sed -e 's/"released"/"reclaimable"/' -e 's/"exited"/"live"/' "$WORKERS" > "$WORKERS.next"
mv "$WORKERS.next" "$WORKERS"
printf '%s\r\n' '- Identity: term_old' '- Kind: terminal' > "$sub/state/lock.md"
out=$(cleanup)
grep -Fq 'dead session lock term_old' <<< "$out" && [ -f "$sub/state/lock.md" ] || fail 'preview did not list the dead lock safely'
out=$(cleanup --apply)
[ ! -e "$sub/state/lock.md" ] && grep -Fq 'Released the dead session lock for term_old' <<< "$out" ||
  fail 'cleanup did not release a dead lock'
[ ! -e "$edge" ] && exists_branch afterrelease || fail 'release and eligible worktree cleanup did not run together'

add_worktree redundant
cleanup --apply --retain "$repo" -- "$edge"
[ ! -e "$edge" ] && exists_branch redundant || fail "retain cleanup did not preserve the branch"

add_worktree explicit
touch "$edge/untracked"
cleanup --apply --retain "$repo" --delete-branch -- "$edge"
[ -d "$edge" ] && exists_branch explicit || fail "explicit branch deletion bypassed retain checks"
rm "$edge/untracked"
out=$(cleanup --retain "$repo" --delete-branch -- "$edge")
[[ "$out" == *"delete branch explicit if safe"* ]] || fail "explicit deletion was missing from the preview"
cleanup --apply --retain "$repo" --delete-branch -- "$edge"
[ ! -e "$edge" ] && ! exists_branch explicit || fail "explicit cleanup did not delete the eligible branch"
echo "cleanup tests passed"
