#!/usr/bin/env bash
# Run with bash tests/launch-gate.sh. All starts use a stub Orca and temporary quota sources.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch/tmp" HOME="$scratch/home with a space" ORCA_LOG="$scratch/orca.log"
export PATH="$scratch/bin:$PATH"
unset ORCHESTRATOR_RESUME_QUOTA
ws="$scratch/launch super"
resume_state="$ws/state/resume"
claude="$HOME/.claude/orchestrator-claude-limits"
codex="$HOME/.codex/sessions/2026/rollout-gate.jsonl"
mkdir -p "$scratch/bin" "$TMPDIR" "$ws" "$(dirname "$claude")" "$(dirname "$codex")"
printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$ORCA_LOG"
[ "$1 $2" = 'orchestration worker-start' ] || exit 99
if [ "${START_SPEC_STDIN:-}" = 1 ]; then
  # launch.sh saves a piped spec first, so Orca gets a file path, never stdin
  prev=""
  for arg do
    case "$prev" in --spec-file) cat -- "$arg" >> "$ORCA_LOG" ;; esac
    case "$arg" in --spec-file=*) cat -- "${arg#*=}" >> "$ORCA_LOG" ;; esac
    prev=$arg
  done
fi
case "${START_FAILURE:-}" in
  model|model-twice|model-text)
    for arg do
      case "$arg" in
        --model|--model=*)
          if [ "$START_FAILURE" = model-text ]; then
            echo 'Unknown model: retired-model' >&2
          else
            echo '{"ok":false,"error":{"code":"unknown_model"}}'
          fi
          exit 1 ;;
      esac
    done
    if [ "$START_FAILURE" = model-twice ]; then
      echo '{"ok":false,"error":{"message":"Unknown model: default"}}'
      exit 2
    fi ;;
  possible-start)
    echo '{"ok":false,"error":{"code":"unknown_model"},"result":{"dispatchId":"ctx_possible"}}'
    exit 1 ;;
  other)
    echo '{"ok":false,"error":{"message":"Timeout while running spec Unknown model"}}'
    exit 1 ;;
esac
echo '{"ok":true,"result":{"dispatchId":"ctx_stub"}}'
EOF
chmod +x "$scratch/bin/orca"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
expect_output() { grep -Fq -- "$1" <<< "$out" || fail "missing '$1': $out"; }
iso_of() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
epoch_of() { date -u -d "$1" +%s 2>/dev/null || date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s; }

run_launch() {
  local expected=$1 status=0 bash_option=--
  shift
  [ "${TRACE:-0}" = 0 ] || bash_option=-x
  : > "$ORCA_LOG"
  began=$(date +%s)
  out=$(bash "$bash_option" "$scripts/launch.sh" "$ws" "$@" --spec 'gate test' 2> "$scratch/stderr") || status=$?
  ended=$(date +%s)
  [ "$status" = "$expected" ] || fail "expected exit $expected, got $status: $out $(cat "$scratch/stderr")"
  if [ "$status" = 0 ]; then
    grep -qx 'worker-start' "$ORCA_LOG" || fail 'go verdict did not start a worker'
  else
    [ ! -s "$ORCA_LOG" ] || fail "refusal called Orca: $(cat "$ORCA_LOG")"
  fi
}

expect_reset() {
  grep -Fxq "reset-at: $(iso_of "$1") (not queued)" <<< "$out" || fail "wrong reset time: $out"
  if grep -q '^resume-at:' <<< "$out"; then fail "unconfirmed resume: $out"; fi
}

expect_backoff() {
  local delay=$1 iso reset
  iso=$(sed -n 's/^reset-at: \([^ ]*\) (not queued)$/\1/p' <<< "$out")
  [ -n "$iso" ] || fail "missing backoff time: $out"
  reset=$(epoch_of "$iso") || fail "invalid backoff time: $iso"
  [ "$reset" -ge "$((began + delay))" ] && [ "$reset" -le "$((ended + delay))" ] || fail "wrong backoff: $out"
  expect_reset "$reset"
}

claude_limits() {
  printf 'five_hour %s %s\r\nseven_day %s %s\r\n' "$1" "$2" "$3" "$4" > "$claude"
}

now=$(date +%s)
short_reset=$((now + 3600))
long_reset=$((now + 86400))

# T1: a long window in the warning range goes. Keep just the highest reading of each kind.
claude_limits 5 "$short_reset" 85 "$long_reset"
printf 'seven_day_opus 29 %s\n' "$long_reset" >> "$claude"
run_launch 0 --no-resume --agent claude
grep -q '^usage check: .*seven_day limit 85 %' <<< "$out" || fail "long window note missing: $out"
reading=$(cut -f1 "$resume_state/claude.last" | sort -u)
[ "$reading" -ge "$began" ] && [ "$reading" -le "$ended" ] || fail 'wrong reading timestamp'
[ "$(cut -f2- "$resume_state/claude.last")" = "$(printf '5\tshort\t%s\n85\tlong\t%s\n' "$short_reset" "$long_reset")" ] || fail 'wrong cached windows'

# T2 and T3: a short warning requires --essential. A long refusal ignores it.
claude_limits 85 "$short_reset" 5 "$long_reset"
run_launch 3 --no-resume --agent claude
expect_reset "$((short_reset + 300))"
run_launch 0 --essential --no-resume --agent claude
claude_limits 5 "$short_reset" 96 "$long_reset"
run_launch 3 --essential --no-resume --agent claude
expect_reset "$((long_reset + 300))"

# Both windows refuse. The latest reset wins whichever window it belongs to.
for resets in "$short_reset $long_reset" "$long_reset $short_reset"; do
  read -r first second <<< "$resets"
  claude_limits 85 "$first" 96 "$second"
  run_launch 3 --no-resume
  expect_output 'five_hour limit'
  expect_output 'seven_day limit'
  expect_reset "$((long_reset + 300))"
done

# Replay receives the reset without starting its own automation.
ORCHESTRATOR_RESUME_QUOTA="$scratch/handback" run_launch 3
expect_output "resume-at: $(iso_of "$((long_reset + 300))")"
[ "$(cat "$scratch/handback")" = "$(iso_of "$((long_reset + 300))")" ] || fail 'wrong replay handback'

# A missing Claude limits file can still use a current, previously read long window.
rm "$claude"
run_launch 3 --essential --no-resume
expect_output 'last reading for claude long window'
expect_reset "$((short_reset + 300))"
printf '%s\t90\tshort\t%s\n' "$((now - 18001))" "$short_reset" > "$resume_state/claude.last"
run_launch 0 --no-resume
expect_output 'quota not read:'

# T7 and T24: read real Codex rollouts, including from a home path with spaces.
printf '{"payload":{"rate_limits":{"primary":{"used_percent":90,"resets_at":%s}}}}\n' "$short_reset" > "$codex"
TRACE=1 run_launch 0 --essential --no-resume --agent=codex --model=x --environment local
expect_output "Codex's own quota 90 %"
grep -Eq 'quota\.sh.* codex --model x$' "$scratch/stderr" || fail 'model was not forwarded to quota.sh'
expected_args=$(printf 'orchestration\nworker-start\n--agent=codex\n--model=x\n--environment\nlocal\n--spec\ngate test\n--json\n')
[ "$(cat "$ORCA_LOG")" = "$expected_args" ] || fail 'worker-start arguments changed'

rm "$codex"
run_launch 3 --no-resume --agent codex
expect_output 'last reading for codex short window'
expect_reset "$((short_reset + 300))"
run_launch 0 --essential --no-resume --agent codex
printf '%s\t90\tshort\t%s\r\n' "$((now - 18001))" "$short_reset" > "$resume_state/codex.last"
run_launch 0 --no-resume --agent codex
expect_output 'quota not read:'
printf '%s\t99\tlong\t%s\n' "$now" "$((now - 1))" > "$resume_state/codex.last"
run_launch 0 --no-resume --agent codex
expect_output 'quota not read:'

# T8: count only unknown resets, including cached ones, and clear the counter on go.
claude_limits 99 - 5 "$long_reset"
run_launch 3 --no-resume
expect_backoff 1800
[ "$(cat "$resume_state/claude.backoff")" = 1 ] || fail 'wrong first backoff count'
run_launch 3 --no-resume
expect_backoff 3600
[ "$(cat "$resume_state/claude.backoff")" = 2 ] || fail 'wrong second backoff count'
claude_limits 99 "$short_reset" 5 "$long_reset"
run_launch 3 --no-resume
expect_reset "$((short_reset + 300))"
[ "$(cat "$resume_state/claude.backoff")" = 2 ] || fail 'a known reset changed the backoff count'
claude_limits 99 - 5 "$long_reset"
run_launch 3 --no-resume
expect_backoff 7200
rm "$claude"
for count in 4 5; do
  run_launch 3 --no-resume
  expect_backoff 14400
  [ "$(cat "$resume_state/claude.backoff")" = "$count" ] || fail 'wrong capped backoff count'
done
claude_limits 99 - 96 "$long_reset"
run_launch 3 --no-resume
expect_reset "$((long_reset + 300))"
[ "$(cat "$resume_state/claude.backoff")" = 6 ] || fail 'an unknown reset did not count alongside a known reset'
claude_limits 5 "$short_reset" 5 "$long_reset"
run_launch 0 --no-resume
[ ! -e "$resume_state/claude.backoff" ] || fail 'go did not clear backoff'

# An unknown model reuses the checked start arguments except for model and effort.
printf '%s\n' '{"level":"super","bot":"stub","tiers":{"claude":{"strong":{"model":"retired-model"}}}}' > "$ws/.orchestrator.json"
START_FAILURE=model run_launch 0 --no-resume --model retired-model --effort high --task-title '--effort=literal'
[ "$(grep -cx worker-start "$ORCA_LOG")" = 2 ] || fail 'unknown model was not retried once'
[ "$(grep -cx -- '--model' "$ORCA_LOG")" = 1 ] || fail 'retry kept --model'
[ "$(grep -cx -- '--effort' "$ORCA_LOG")" = 1 ] || fail 'retry kept --effort'
[ "$(grep -cx -- '--effort=literal' "$ORCA_LOG")" = 2 ] || fail 'retry removed the task title'
grep -Fq 'tiers.claude.strong.model' "$scratch/stderr" || fail 'warning did not identify the tier'
grep -Fxq $'model\t' "$ws/state/launches/ctx_stub.argv" || fail 'record kept the rejected model'

: > "$ORCA_LOG"
out=$(printf '%s\n' 'spec on stdin' | START_SPEC_STDIN=1 START_FAILURE=model-text \
  bash "$scripts/launch.sh" "$ws" --no-resume --model=retired-model --effort=high --spec-file - 2> "$scratch/stderr") || fail 'explicit stderr model rejection did not retry'
[ "$(grep -cx worker-start "$ORCA_LOG")" = 2 ] || fail 'stderr rejection did not retry once'
[ "$(grep -cx 'spec on stdin' "$ORCA_LOG")" = 2 ] || fail 'the retry lost stdin'
[ "$(grep -cx -- '--model=retired-model' "$ORCA_LOG")" = 1 ] || fail 'retry kept --model='
[ "$(grep -cx -- '--effort=high' "$ORCA_LOG")" = 1 ] || fail 'retry kept --effort='

for failure in model-twice possible-start other; do
  : > "$ORCA_LOG"
  rc=0; attempts=1; expected=1
  [ "$failure" != model-twice ] || { attempts=2; expected=2; }
  out=$(START_FAILURE=$failure bash "$scripts/launch.sh" "$ws" --no-resume --spec test --model retired-model 2> "$scratch/stderr") || rc=$?
  [ "$rc" = "$expected" ] || fail "$failure returned $rc: $out"
  [ "$(grep -cx worker-start "$ORCA_LOG")" = "$attempts" ] || fail "wrong attempt count for $failure"
done

# Antigravity has no live source. Its worst cached line is long and does not need --essential.
printf '%s\t85\tshort\t-\n%s\t90\tlong\t-\n' "$now" "$now" > "$resume_state/antigravity.last"
run_launch 0 --no-resume --agent antigravity
expect_output 'last reading for antigravity long window 90 %'

# Claude's token budget remains a short window, including without the status-line file.
rm "$claude" "$resume_state/claude.last"
printf '%s\n' '{"level":"super","bot":"stub","limits":{"usage":{"window_hours":5,"budget":1000}}}' > "$ws/.orchestrator.json"
project=$(cd "$ws" && (pwd -W 2>/dev/null || pwd) | sed 's#[:\\/._ ]#-#g')
mkdir -p "$HOME/.claude/projects/$project"
printf '{"timestamp":"%s","message":{"usage":{"input_tokens":850}}}\n' "$(iso_of "$now")" > "$HOME/.claude/projects/$project/transcript.jsonl"
run_launch 3 --no-resume
expect_output 'Claude tokens read in the window'
expect_reset "$((now + 18000 + 300))"
run_launch 0 --essential --no-resume
expect_output 'budget 85 %'
claude_limits 5 "$short_reset" 96 "$long_reset"
run_launch 3 --no-resume
expect_output 'Claude tokens read in the window'
expect_output 'seven_day limit'
expect_reset "$((long_reset + 300))"


# A spec piped on stdin is saved once to an owner-scoped file before it is queued or recorded.
printf '%s\n' '{"level":"super","bot":"stub"}' > "$ws/.orchestrator.json"
stub_scripts="$scratch/scripts-copy"
cp -R "$scripts" "$stub_scripts"
printf '#!/usr/bin/env bash\nprintf "%%s\n" "$@" > "%s/resume-args"\n' "$scratch" > "$stub_scripts/resume.sh"
claude_limits 5 "$short_reset" 96 "$long_reset"
piped=$'piped spec line 1\nline 2 with trailing blanks\n\n'
rc=0
out=$(printf '%s' "$piped" | bash "$stub_scripts/launch.sh" "$ws" --agent claude --spec-file - --task-title T-9 2> "$scratch/stderr") || rc=$?
[ "$rc" = 3 ] || fail "piped spec refusal returned $rc: $out"
queued_spec=$(awk 'p { print; exit } $0 == "--spec-file" { p = 1 }' "$scratch/resume-args")
[ -n "$queued_spec" ] && [ "$queued_spec" != - ] && [ "${queued_spec##*/}" != - ] || fail "queued line lost the spec: $(cat "$scratch/resume-args")"
[ -f "$queued_spec" ] || fail "queued spec file does not exist: $queued_spec"
case "$queued_spec" in *"/state/launches/specs/"*) ;; *) fail "queued spec is not under the owner's state: $queued_spec" ;; esac
[ "$(cat "$queued_spec"; printf .)" = "$piped." ] || fail 'queued spec content differs from the piped text'
[ ! -e "$ws/-" ] || fail 'a file named - was created'
# --spec-file=- takes the same path, and a file literally named "-" is never the spec
(cd "$scratch" && printf 'file named dash\n' > ./-)
rc=0
out=$(cd "$scratch" && printf 'from stdin\n' | bash "$stub_scripts/launch.sh" "$ws" --agent claude --spec-file=- 2> "$scratch/stderr") || rc=$?
[ "$rc" = 3 ] || fail "--spec-file=- refusal returned $rc"
queued_spec=$(grep -- '^--spec-file=' "$scratch/resume-args" | cut -d= -f2-)
[ "$(cat "$queued_spec")" = 'from stdin' ] || fail 'the file named - was used as the spec'
# an immediate launch delivers the same text and records a readable spec path
claude_limits 5 "$short_reset" 5 "$long_reset"
: > "$ORCA_LOG"
out=$(printf '%s' "$piped" | START_SPEC_STDIN=1 bash "$stub_scripts/launch.sh" "$ws" --agent claude --spec-file - 2> "$scratch/stderr") || fail "piped launch failed: $out $(cat "$scratch/stderr")"
recorded=$(eval "set -- $(sed -n 's/^argv	//p' "$ws/state/launches/ctx_stub.argv")"; while [ $# -gt 1 ]; do [ "$1" = --spec-file ] && { printf '%s' "$2"; break; }; shift; done)
[ -f "$recorded" ] && [ "$(cat "$recorded"; printf .)" = "$piped." ] || fail "recorded spec path unreadable or different: $recorded"
grep -Fxq 'piped spec line 1' "$ORCA_LOG" || fail 'the launch did not deliver the piped text'
echo 'Launch gate tests passed'
