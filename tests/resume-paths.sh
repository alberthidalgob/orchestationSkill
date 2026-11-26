#!/usr/bin/env bash
# Run with bash tests/resume-paths.sh. The replay accepts this skill's scripts written in any
# path form (a symlinked folder, backslashes) and nothing else, and a --run that cannot take the
# queue lock says so and leaves the queue alone. Stub Orca only.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
skill=$(dirname "$scripts")
scratch=$(mktemp -d)
link="$scratch/skill link"
cleanup() {
  if [ -n "${holder:-}" ]; then kill "$holder" 2>/dev/null || true; fi
  if [ -d "$link" ] && command -v cygpath > /dev/null 2>&1; then
    MSYS_NO_PATHCONV=1 cmd /c rmdir "$(cygpath -w "$link")" > /dev/null 2>&1 || true
  fi
  rm -f "$link" 2>/dev/null || true
  rm -rf "$scratch"
}
trap cleanup EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home" ORCA_LOG="$scratch/orca.log"
export PATH="$scratch/bin:$PATH"
unset ORCHESTRATOR_RESUME_QUOTA
ws="$scratch/paths ws"
queue="$ws/state/resume/claude.queue"
mkdir -p "$scratch/bin" "$TMPDIR" "$HOME/.claude" "$ws"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ORCA_LOG"
case "$1 $2" in
  'orchestration worker-start') echo '{"ok":true,"result":{"dispatchId":"ctx_p"}}' ;;
  'automations list') echo '{"ok":true,"result":{"automations":[]}}' ;;
  'automations create')
    echo '{"ok":true,"result":{"automation":{"id":"cccccccc-cccc-cccc-cccc-cccccccccccc"}}}' ;;
  'automations remove') printf '{"ok":true,"result":{"removed":true,"id":"%s"}}\n' "$3" ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
starts() { grep -c '^orchestration worker-start' "$ORCA_LOG" || true; }
# queue_with <launch.sh path>: one queued start of T-9 that runs launch.sh from that path.
queue_with() {
  rm -f "$queue"
  bash "$scripts/resume.sh" "$ws" '2099-01-01T00:00:00Z' bash "$1" "$ws" \
    --agent claude --task-title T-9 --spec x > /dev/null
  : > "$ORCA_LOG"
}

# A symlinked skill folder (a junction on Windows) names the same launch.sh.
if command -v cygpath > /dev/null 2>&1; then
  MSYS_NO_PATHCONV=1 cmd /c mklink /J "$(cygpath -w "$link")" "$(cygpath -w "$skill")" > /dev/null 2>&1 ||
    ln -s "$skill" "$link"
else
  ln -s "$skill" "$link"
fi
[ -f "$link/scripts/launch.sh" ] || fail 'could not make the skill link'
queue_with "$link/scripts/launch.sh"
out=$(bash "$scripts/resume.sh" "$ws" --run claude 2>&1) || fail "replay failed: $out"
[ "$(starts)" = 1 ] && [ ! -s "$queue" ] || fail "a symlinked skill path was not replayed: $out"

# The same path in the native form with backslashes (C:\... on Windows).
native_scripts=$(cd "$scripts" && (pwd -W 2>/dev/null || pwd))
queue_with "${native_scripts//\//\\}\\launch.sh"
out=$(bash "$scripts/resume.sh" "$ws" --run claude 2>&1) || fail "replay failed: $out"
[ "$(starts)" = 1 ] && [ ! -s "$queue" ] || fail "a backslash skill path was not replayed: $out"

# Another launch.sh is not this skill's and is refused.
mkdir -p "$scratch/other/scripts"
cp "$scripts/launch.sh" "$scratch/other/scripts/launch.sh"
queue_with "$scratch/other/scripts/launch.sh"
out=$(bash "$scripts/resume.sh" "$ws" --run claude 2>&1) || fail "replay failed: $out"
[ "$(starts)" = 0 ] || fail "another folder's launch.sh was run: $out"
grep -q 'T-9' "$ws/state/resume/claude.dead" || fail "the foreign line did not go to dead: $out"

# A queue lock held by a live process: --run fails loudly and changes nothing.
queue_with "$scripts/launch.sh"
before=$(cat "$queue")
sleep 60 &
holder=$!
bash "$scripts/lock.sh" take "$ws/state/resume/.lock" 0 --pid "$holder" || fail 'could not hold the lock'
rc=0
out=$(ORCHESTRATOR_LOCK_TIMEOUT=0 bash "$scripts/resume.sh" "$ws" --run claude 2>&1) || rc=$?
[ "$rc" != 0 ] || fail "a lock timeout exited 0: $out"
grep -Fq "resume: lock timeout on $(cd "$ws" && (pwd -W 2>/dev/null || pwd))/state/resume/claude.queue, nothing replayed" <<< "$out" ||
  fail "no lock timeout message: $out"
[ "$(cat "$queue")" = "$before" ] || fail "the queue changed on a lock timeout: $(cat "$queue")"
[ "$(starts)" = 0 ] || fail "a start ran on a lock timeout: $out"

echo 'Resume path tests passed'
