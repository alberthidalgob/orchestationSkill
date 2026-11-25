#!/usr/bin/env bash
# Run with bash tests/reload-hook-cost.sh. The startup hook (reload.sh) makes no Orca call, even
# with launch records: a stub orca that sleeps 5 s and logs each call must never run.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export STUB="$scratch/stub"
mkdir -p "$scratch/bin" "$STUB"
cat > "$scratch/bin/orca" <<'STUBEND'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB/calls"
sleep 5
echo '{"ok":true,"result":{}}'
STUBEND
chmod +x "$scratch/bin/orca"
export PATH="$scratch/bin:$PATH"

fail() { echo "FAIL: $*" >&2; exit 1; }
now_ms() { # milliseconds; whole seconds where bash has no EPOCHREALTIME
  if [ -n "${EPOCHREALTIME:-}" ]; then local t=${EPOCHREALTIME/[.,]/}; echo $((10#$t / 1000)); else echo $((SECONDS * 1000)); fi
}

ws="$scratch/my workspace"
mkdir -p "$ws/state/launches"
printf '%s\n' '{"level":"super","name":"test"}' > "$ws/.orchestrator.json"
for i in 1 2 3; do
  printf 'dispatch\tctx_%s\nagent\tclaude\nterminal\tterm_%s\n' "$i" "$i" > "$ws/state/launches/ctx_$i.argv"
done
hook_input=$(printf '{"hookEventName":"SessionStart","source":"startup","cwd":"%s"}' "$(cd "$ws" && (pwd -W 2>/dev/null || pwd) | sed 's#\\#/#g')")

# run <input> <command...>: no Orca call on any try, and one of up to 3 tries ends under 3 s.
# Any Orca call costs 5 s with this stub, so the best of 3 still catches one; it only absorbs a
# slow, loaded machine (Git Bash forks can take 100 ms each).
run() {
  local input=$1 start end out best=999999 try
  shift
  for try in 1 2 3; do
    : > "$STUB/calls"
    start=$(now_ms)
    out=$(printf '%s' "$input" | "$@") || fail "$label failed"
    end=$(now_ms)
    [ ! -s "$STUB/calls" ] || fail "reload ($label) called orca: $(cat "$STUB/calls")"
    [ $((end - start)) -lt "$best" ] && best=$((end - start))
    [ "$best" -lt 3000 ] && break
  done
  [ "$best" -lt 3000 ] || fail "reload ($label) took $best ms at best"
  printf '%s\n' "$out"
}

label=full; out=$(run '' bash "$scripts/reload.sh" "$ws")
grep -q '^- 3 launch record(s): if a worker may have stopped on a limit, run `bash .*continuation\.sh scan .*`\.$' <<< "$out" ||
  fail "no scan line: $out"
label=summary; out=$(run '' bash "$scripts/reload.sh" --summary "$ws")
grep -q '^- 3 launch record(s):' <<< "$out" || fail "summary has no scan line"
label=hook; out=$(run "$hook_input" env -u CLAUDE_PROJECT_DIR bash "$scripts/reload.sh")
grep -q '^- 3 launch record(s):' <<< "$out" || fail "hook run has no scan line: $out"
label=antigravity
out=$(CLAUDE_PROJECT_DIR="$ws" run '{"hookEventName":"PreInvocation","invocationNum":0}' bash "$scripts/reload.sh")
grep -q 'launch record(s)' <<< "$out" || fail "antigravity run has no scan line"

rm "$ws"/state/launches/*.argv
label=none; out=$(run '' bash "$scripts/reload.sh" "$ws")
if grep -q 'launch record' <<< "$out"; then fail "scan line printed with no launch record"; fi

echo "reload hook cost ok"
