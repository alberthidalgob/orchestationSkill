#!/usr/bin/env bash
# Run with bash tests/orca.sh. All wrapper calls use a stub.
set -eu
cd "$(dirname "$0")/.."
script=.claude/skills/orchestrator/scripts/orca.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/bin" "$scratch/my workspace"
export PATH="$scratch/bin:$PATH" TMPDIR="$scratch"
export ORCA_RESULT="$scratch/result" ORCA_ARGS="$scratch/args" ORCA_RC=0
ws="$scratch/my workspace"
printf '{}\n' > "$ws/.orchestrator.json"
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\n" "$@" > "$ORCA_ARGS"' \
  'if [ "$1 $2" = "orchestration check" ] && [[ " $* " == *" --format "* && " $* " != *" --json "* ]]; then' \
  '  printf "%s\n" "msg_1 term_a worker_done Ready" "msg_2 term_b question Follow-up"; exit 0' \
  'fi' \
  'if [ -n "${ORCA_SEND_LOG:-}" ]; then' \
  '  printf "%s\n" "$*" >> "$ORCA_SEND_LOG"' \
  '  case "$1 $2" in' \
  '    "orchestration send")' \
  '      if [[ " $* " == *" --body-file=- "* ]]; then' \
  '        cat >> "$ORCA_SEND_LOG.stdin"' \
  '      fi' \
  '      if [[ " $* " == *" --to term_s "* || " $* " == *" --to=term_s "* ]]; then' \
  '        printf "%s\n" "{\"ok\":true,\"result\":{\"state\":\"sent\"}}"; exit 0' \
  '      fi' \
  '      cat "$ORCA_RESULT"' \
  '      if [ "$ORCA_RC" -ne 0 ]; then echo "session refused" >&2; fi; exit "$ORCA_RC" ;;' \
  '    "agent list")' \
  '      if [ -n "$ORCA_INVENTORY" ]; then cat "$ORCA_INVENTORY"; exit 0; fi' \
  '      printf "%s\n" "{\"ok\":true,\"result\":{\"agents\":[{\"orcaSessionId\":\"orca_session_id:s1\",\"paneKey\":\"tab:leaf\"}]}}"; exit 0 ;;' \
  '    "terminal list")' \
  '      printf "%s\n" "{\"ok\":true,\"result\":{\"terminals\":[{\"tabId\":\"tab\",\"leafId\":\"other\",\"handle\":\"term_other\"},{\"tabId\":\"tab\",\"leafId\":\"leaf\",\"handle\":\"term_s\",\"state\":\"running\"}]}}"; exit 0 ;;' \
  '  esac' \
  'fi' \
  'cat "$ORCA_RESULT"' 'exit "$ORCA_RC"' > "$scratch/bin/orca"
chmod +x "$scratch/bin/orca"

fail() { echo "FAIL: $*" >&2; exit 1; }
wrap() { bash "$script" "$ws" "$@"; }
long=$(printf '%200s' '' | tr ' ' x)
{
  printf '%s\n' '{ "ok": true, "result": {'
  printf '%s\n' '"dispatchId":"dispatch_test","terminal":"term_test",'
  printf '%s\n' '"receipts":[null'
  for ((i=0; i<16; i++)); do printf ',{"id":%d}\n' "$i"; done
  printf '%s\n' '], "next": {"action":"check"}, "failedStage":"agent_readiness",'
  printf '%s\n' '"stage":"settled", "warning":"turn_start_unobserved",'
  printf '%s\n' '"warnings":["turn_start_unobserved"], "keepOpenByDefault":true, "autoReleaseAt":123,'
  printf '%s\n' '"recovery":{"command":"orca orchestration worker-show"},'
  printf '%s\n' '"setup":{"status":"ok"}, "effects":[], "residualResources":[]'
  printf '%s\n' '} }'
} > "$ORCA_RESULT"

out=$(wrap orchestration worker-start)
for field in 'dispatchId="dispatch_test"' 'terminal="term_test"' 'next={"action":"check"}' \
  'failedStage="agent_readiness"' 'stage="settled"' 'warning="turn_start_unobserved"' \
  'warnings=["turn_start_unobserved"]' 'keepOpenByDefault=true' 'autoReleaseAt=123' \
  'recovery={"command":"orca orchestration worker-show"}' 'setup={"status":"ok"}' \
  'effects=[]' 'residualResources=[]'; do
  [[ "$out" == *"$field"* ]] || fail "compact result omitted $field"
done
answer_path=${out##*'(whole answer: '}
answer_path=${answer_path%)}
cmp -s "$answer_path" "$ORCA_RESULT" || fail "saved answer path is unreadable or incorrect"
if command -v cygpath >/dev/null 2>&1; then
  [[ "$answer_path" == "$(cygpath -m "$answer_path")" ]] || fail "answer path is not Windows-readable"
fi
grep -A1 -x -- '--environment' "$ORCA_ARGS" | grep -qx local || fail "missing local environment"

file="$scratch/path with spaces.md"
expected_file=$file
case "$OSTYPE" in msys*|cygwin*) expected_file=$(cygpath -m -- "$file") ;; esac
for flag in --body-file --spec-file; do
  command=(orchestration send)
  [ "$flag" != --spec-file ] || command=(orchestration worker-start)
  wrap "${command[@]}" "$flag" "$file" > /dev/null
  grep -A1 -Fx -- "$flag" "$ORCA_ARGS" | grep -Fxq -- "$expected_file" || fail "$flag path was not forwarded"
  wrap "${command[@]}" "$flag=$file" > /dev/null
  grep -Fxq -- "$flag=$expected_file" "$ORCA_ARGS" || fail "$flag equals-form path was not forwarded"
done
wrap orchestration send --body "--body-file=$file" --body-file 'relative name.md' > /dev/null
grep -Fxq -- "--body-file=$file" "$ORCA_ARGS" || fail "body text was treated as a file argument"
grep -Fxq 'relative name.md' "$ORCA_ARGS" || fail "relative path changed"

printf '{"ok":true,"message":"before \\"quote\\" %s tail","state":"ready"}\n' "$long" > "$ORCA_RESULT"
out=$(wrap orchestration send --type status)
[[ "$out" == *'message="before \"quote\" '*...*'state="ready"'* ]] || fail "long message was not truncated"
[[ "$out" != *"$long"* ]] || fail "compact output included the entire message"

export ORCA_RC=7
rc=0
wrap orchestration worker-start > "$scratch/failed" || rc=$?
[ "$rc" -eq 7 ] || fail "wrapper did not propagate exit status"
sed '$d' "$scratch/failed" > "$scratch/failed-answer"
cmp -s "$scratch/failed-answer" "$ORCA_RESULT" || fail "failed call did not print the whole answer"
grep -q '^(whole answer: ' "$scratch/failed" || fail "failed action lost its replay receipt"
wrap --whole orchestration worker-start > "$scratch/failed" || [ "$?" -eq 7 ] || fail "wrong --whole failure status"
cmp -s "$scratch/failed" "$ORCA_RESULT" || fail "--whole failure mixed receipt metadata with the answer"
cp "$ORCA_RESULT" "$scratch/nonempty"
: > "$ORCA_RESULT"
wrap orchestration worker-start > "$scratch/failed" || [ "$?" -eq 7 ] || fail "wrong empty failure status"
grep -qx '(whole answer: .*\.json)' "$scratch/failed" || fail "silent failure lost its replay receipt"
mv "$scratch/nonempty" "$ORCA_RESULT"
export ORCA_RC=0

for opt in --whole --full; do
  wrap "$opt" orchestration send > "$scratch/whole"
  cmp -s "$scratch/whole" "$ORCA_RESULT" || fail "$opt did not print the whole answer"
  ! grep -qx -- "$opt" "$ORCA_ARGS" || fail "wrapper flag reached Orca"
done
wrap orchestration send --full > /dev/null
grep -qx -- '--full' "$ORCA_ARGS" || fail "Orca --full was consumed"

for opt in --on --environment; do
  wrap orchestration worker-start "$opt" selected > /dev/null
  grep -A1 -x -- "$opt" "$ORCA_ARGS" | grep -qx selected || fail "target was not forwarded"
  ! grep -qx local "$ORCA_ARGS" || fail "local environment overrode explicit target"
done
wrap orchestration worker-start --environment=selected > /dev/null
! grep -qx local "$ORCA_ARGS" || fail "local environment overrode equals-form target"
wrap terminal send --text example > /dev/null
! grep -qx -- '--environment' "$ORCA_ARGS" || fail "terminal command gained an environment"

# Every workflow call targets this machine, even with ORCA_ENVIRONMENT exported; a named target stays.
printf '{"ok":true,"result":{"agents":[]}}\n' > "$ORCA_RESULT"
export ORCA_ENVIRONMENT=remote-x
for cmd in "agent launch --agent a" "agent list" "automations list" "agent show --id x" "orchestration check"; do
  wrap $cmd > /dev/null
  grep -A1 -x -- '--environment' "$ORCA_ARGS" | grep -qx local || fail "no local environment on: $cmd"
done
expected=$(printf '%s\n' 'msg_1 term_a worker_done Ready' 'msg_2 term_b question Follow-up')
for format in '' --format; do
  check_args=(orchestration check --peek)
  [ -z "$format" ] || check_args+=("$format")
  [ "$(wrap "${check_args[@]}")" = "$expected" ] || fail "check did not print the formatted rows"
  [ "$(grep -cx -- '--format' "$ORCA_ARGS")" = 1 ] || fail "check did not request text once"
  ! grep -qx -- '--json' "$ORCA_ARGS" || fail "check requested JSON with text format"
done
wrap orchestration check --json > "$scratch/check-json"
cmp -s "$scratch/check-json" "$ORCA_RESULT" || fail "explicit check JSON did not print the whole answer"
wrap orchestration worker-list > "$scratch/read-json"
cmp -s "$scratch/read-json" "$ORCA_RESULT" || fail "another read did not print the whole answer"
wrap agent hooks status > /dev/null
! grep -qx -- '--environment' "$ORCA_ARGS" || fail "agent hooks gained an environment"
for cmd in "agent list" "automations list" "agent launch --agent a"; do
  wrap $cmd --environment mine > /dev/null
  [ "$(grep -c -x -- '--environment' "$ORCA_ARGS")" = 1 ] && grep -A1 -x -- '--environment' "$ORCA_ARGS" | grep -qx mine || fail "explicit target changed on: $cmd"
  ! grep -qx local "$ORCA_ARGS" || fail "local added beside explicit target on: $cmd"
done
# session.sh goes through orca.sh, so its inventory read is pinned too
printf '{"ok":true,"result":{"agents":[{"orcaSessionId":"orca_session_id:s1","paneKey":"p1"}]}}\n' > "$ORCA_RESULT"
bash .claude/skills/orchestrator/scripts/session.sh alive s1 > /dev/null || fail "session.sh alive failed"
grep -A1 -x -- '--environment' "$ORCA_ARGS" | grep -qx local || fail "session.sh did not pin the environment"
unset ORCA_ENVIRONMENT

export ORCA_SEND_LOG="$scratch/send-log"
export ORCA_RC=7
printf '{"ok":false,"error":{"code":"session_caller_terminal_agent"}}\n' > "$ORCA_RESULT"
out=$(wrap orchestration send --to orca_session_id:s1 --subject hello --body '--to=orca_session_id:other' 2> "$scratch/send-err")
[[ "$out" == *'state="sent"'* ]] || fail "terminal fallback did not return the successful send"
[ "$(wc -l < "$scratch/send-err")" = 1 ] && grep -q 'retrying the send to terminal term_s' "$scratch/send-err" ||
  fail "terminal fallback did not report the retry once"
[ "$(grep -c '^orchestration send ' "$ORCA_SEND_LOG")" = 2 ] || fail "expected exactly two sends"
grep -q '^orchestration send --to term_s --subject hello --body --to=orca_session_id:other ' "$ORCA_SEND_LOG" ||
  fail "fallback changed an argument besides the recipient"

printf 'line one\nline two\n\n' > "$scratch/stdin-body"
cat "$scratch/stdin-body" "$scratch/stdin-body" > "$scratch/expected-stdin"
wrap orchestration send --to=orca_session_id:s1 --subject stdin --body-file=- < "$scratch/stdin-body" > /dev/null 2> "$scratch/send-err"
cmp -s "$scratch/expected-stdin" "$ORCA_SEND_LOG.stdin" || fail "fallback changed the stdin body"

: > "$ORCA_SEND_LOG"
rc=0
wrap orchestration send --to=orca_session_id:absent --subject hello > "$scratch/missing-answer" 2> "$scratch/send-err" || rc=$?
[ "$rc" = 7 ] && grep -qx 'session refused' "$scratch/send-err" || fail "missing handle lost the original error"
grep -Fxq "$(cat "$ORCA_RESULT")" "$scratch/missing-answer" || fail "missing handle lost the original answer"
[ "$(grep -c '^orchestration send ' "$ORCA_SEND_LOG")" = 1 ] || fail "missing handle triggered a second send"

export ORCA_INVENTORY="$scratch/inventory"
printf '{"ok":false,"error":{"code":"session_caller_not_live"}}\n' > "$ORCA_RESULT"
export ORCA_RC=1
: > "$ORCA_SEND_LOG"
rc=0
wrap orchestration send --to orca_session_id:s1 --subject hello > /dev/null 2> "$scratch/send-err" || rc=$?
[ "$rc" = 1 ] && grep -qx 'session refused' "$scratch/send-err" || fail "closed-session failure was changed"
[ "$(wc -l < "$ORCA_SEND_LOG")" = 1 ] || fail "rejected send queried the inventory"

export ORCA_RC=0
printf '{"ok":true,"result":{"state":"sent"}}\n' > "$ORCA_RESULT"
printf '{"ok":true,"result":{"agents":[]}}\n' > "$ORCA_INVENTORY"
: > "$ORCA_SEND_LOG"
out=$(wrap orchestration send --to=orca_session_id:s1 --subject hello 2> "$scratch/send-err")
[[ "$out" == *'state="sent"'* ]] || fail "closed-session warning changed the successful send"
[ "$(wc -l < "$scratch/send-err")" = 1 ] &&
  grep -Eq 'orca_session_id:s1 is not running.*waits in its inbox.*launch.sh' "$scratch/send-err" ||
  fail "closed-session warning was missing or incomplete"
[[ "$(sed -n '1p' "$ORCA_SEND_LOG")" == 'orchestration send '* &&
   "$(sed -n '2p' "$ORCA_SEND_LOG")" == 'agent list '* &&
   "$(wc -l < "$ORCA_SEND_LOG")" = 2 ]] || fail "expected one inventory lookup after the send"

wrap orchestration send --to orca_session_id:s1 --on paired --subject hello > /dev/null 2> "$scratch/send-err"
[ ! -s "$scratch/send-err" ] || fail "remote send was checked against local inventory"
printf '{"ok":true,"result":{"agents":[],"truncated":true}}\n' > "$ORCA_INVENTORY"
wrap orchestration send --to orca_session_id:s1 --subject hello > /dev/null 2> "$scratch/send-err"
[ ! -s "$scratch/send-err" ] || fail "incomplete inventory produced a warning"
unset ORCA_INVENTORY
wrap orchestration send --to orca_session_id:s1 --subject hello > /dev/null 2> "$scratch/send-err"
[ ! -s "$scratch/send-err" ] || fail "live session produced a warning"
unset ORCA_SEND_LOG

printf '{"debug":true}\n' > "$ws/.orchestrator.json"
mkdir -p "$ws/reports/debug.log" # a directory makes the append fail, even as root
: > "$ORCA_RESULT"
export ORCA_RC=7
rc=0
wrap --whole orchestration worker-start > "$scratch/debug-out" 2>&1 || rc=$?
[ "$rc" = 7 ] || fail "debug queue changed Orca's exit status"
[ ! -s "$scratch/debug-out" ] || fail "debug queue added to Orca's output"
record=${script%/*}/record.sh
[ "$(bash "$record" pending "$ws")" = 1 ] || fail "debug entry was not queued"
if bash "$record" flush "$ws" > /dev/null 2>&1; then fail "unwritable log flushed successfully"; fi
[ "$(bash "$record" pending "$ws")" = 1 ] || fail "failed flush lost the debug entry"
rmdir "$ws/reports/debug.log"
bash "$record" flush "$ws" > /dev/null
grep -Fq 'orca orchestration worker-start --json --environment local' "$ws/reports/debug.log" || fail "debug entry was not flushed"
[ "$(bash "$record" pending "$ws")" = 0 ] || fail "successful flush left the debug entry queued"

export ORCA_RC=0
printf '{"ok":true,"result":{"state":"sent"}}\n' > "$ORCA_RESULT"
body=$'first\tline\r\nsecond line\nthird line'
wrap orchestration send --subject $'one\ntwo' --body "$body" > /dev/null
[ "$(bash "$record" pending "$ws")" = 1 ] || fail "multiline command did not queue exactly one entry"
bash "$record" flush "$ws" > /dev/null
[ "$(wc -l < "$ws/reports/debug.log")" = 2 ] || fail "multiline command added multiple log lines"
grep -Fq -- "--subject one … --body <body: ${#body} chars, first line: \"first line \">" "$ws/reports/debug.log" ||
  fail "debug command lost its body summary"
! grep -Eq 'second line|third line' "$ws/reports/debug.log" || fail "debug log included the rest of the body"
echo "Orca wrapper receipts and arguments ok"
