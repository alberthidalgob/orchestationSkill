#!/usr/bin/env bash
# Run with bash tests/tokens.sh. All transcripts are fixtures in a fake home.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home" PATH="$scratch/bin:$PATH"
mkdir -p "$scratch/bin"
printf '%s\n' '#!/usr/bin/env bash' 'exit 99' > "$scratch/bin/orca"
chmod +x "$scratch/bin/orca"

fail() { echo "FAIL: $*" >&2; exit 1; }
encode_fixture() {
  (cd "$1" && (pwd -W 2>/dev/null || pwd)) | tr -d '\r\n' | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g'
}
tokens() { bash "$scripts/tokens.sh" "$ws" --also "$worker" "$@"; }
stamp() {
  date -u -d "-$1 hours" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null ||
    date -u -v-"$1"H +%Y-%m-%dT%H:%M:%SZ
}
event() { # timestamp, extra root fields, message id fields, content, input, cache creation, cache read, output
  printf '{"timestamp":"%s",%s"message":{%s"content":%s,"model":"claude-sonnet","usage":{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":%s}}}\r\n' "$@"
}

ws="$scratch/work (café+test)"
worker="$scratch/worker projects"
mkdir -p "$ws" "$worker"
printf '{}\n' > "$ws/.orchestrator.json"
projects="$HOME/.claude/projects"
main="$projects/$(encode_fixture "$ws")"
extra="$projects/$(encode_fixture "$worker")"
mkdir -p "$main/session/subagents" "$main-old" "$main-subs-a" "$extra" "$extra-subs-b"

now=$(stamp 0)
older=$(stamp 2)
outside=$(stamp 48)
repeat='"requestId":"req-a",'
event "$older" "$repeat" '"id":"msg-thinking",' '[{"type":"thinking"}]' 1000 500 500 1000 > "$main/main.jsonl"
event "$older" "$repeat" '"id":"msg-text",' '[{"type":"text"}]' 1000 500 500 1000 >> "$main/main.jsonl"
event "$older" "$repeat" '"id":"msg-tool",' '[{"type":"tool_use"}]' 1000 500 500 1000 >> "$main/main.jsonl"
event "$now" '"requestId":"req-b",' '' '[]' 9000 0 0 9000 >> "$main/main.jsonl"
event "$now" '"requestId":"req-b",' '' '[]' 2000 0 1000 2000 >> "$main/main.jsonl"
event "$now" '"toolUseResult":{"usage":{"input_tokens":99000}},' '' '[]' 98000 0 0 0 >> "$main/main.jsonl"
event "$outside" '"requestId":"req-outside",' '' '[]' 17000 0 0 0 >> "$main/main.jsonl"
printf '{"timestamp":"%s","message":{"model":"<synthetic>","usage":{"input_tokens":97000}}}\n' "$now" >> "$main/main.jsonl"

event "$now" "$repeat" '' '[]' 4000 0 0 0 > "$main/session/subagents/x.jsonl"
event "$now" "$repeat" '' '[]' 5000 0 0 0 > "$main-subs-a/a.jsonl"
event "$now" "$repeat" '' '[]' 6000 0 0 0 > "$extra/worker.jsonl"
event "$now" '' '' '[]' 96000 0 0 0 > "$main-old/sibling.jsonl"
event "$now" '' '' '[]' 1000 0 0 0 > "$extra-subs-b/child.jsonl"
event "$now" '' '' '[]' 19000 0 0 0 > "$main/old.jsonl"
touch -d '-2 days' "$main/old.jsonl" 2>/dev/null ||
  touch -t "$(date -v -2d +%Y%m%d%H%M.%S)" "$main/old.jsonl"

report=$(tokens --hours 5)
grep -Fq '| super | main | sonnet | 2 | 3k | 3k | 5k | 30% | 3k |' <<< "$report" ||
  fail "super row did not use the two requests' final usage: $report"
grep -Fq '| super · subagent | x | sonnet | 1 |' <<< "$report" || fail 'subagent row missing'
grep -Fq '| sub a | a | sonnet | 1 |' <<< "$report" || fail 'sub row missing'
grep -Fq "| worker $(basename "$extra") | worker | sonnet | 1 |" <<< "$report" || fail 'worker row missing'
grep -Fq "| worker subs-b | child | sonnet | 1 |" <<< "$report" || fail 'worktree under the --also folder missing'
total=$(tokens --hours 5 --total)
[ "$total" = 21000 ] || fail "expected 21000 input tokens in the window, got $total"
oldest=$(tokens --hours 5 --oldest)
[ "$oldest" = "${older%Z}" ] || fail "expected oldest call at $older, got $oldest"

# A resumed session copies a request. The same request remains one call for this label.
event "$older" "$repeat" '"id":"msg-tool",' '[]' 1000 500 500 1000 > "$main/resumed.jsonl"
# Older transcripts can use the message ID. Nested IDs in content are unrelated.
event "$now" '' '"id":"fallback",' '[{"id":"inner-first"}]' 9000 0 0 0 > "$main/fallback.jsonl"
event "$now" '"requestId":null,' '"id":"fallback",' '[{"id":"inner-last"}]' 2000 0 0 0 >> "$main/fallback.jsonl"
event "$now" '' '' '[{"id":"nested","requestId":"nested","toolUseResult":false}]' 2000 0 0 0 >> "$main/fallback.jsonl"
event "$now" '' '' '[{"id":"nested","requestId":"nested"}]' 3000 0 0 0 >> "$main/fallback.jsonl"

report=$(tokens --hours 5)
grep -Fq '| **Total** | | | **9** |' <<< "$report" || fail "expected nine calls: $report"
total=$(tokens --hours 5 --total)
[ "$total" = 28000 ] || fail "expected 28000 input tokens after resume and fallback, got $total"
total=$(tokens --hours 0 --total)
[ "$total" = 64000 ] || fail "expected 64000 all-time input tokens, got $total"
# CLAUDE_CONFIG_DIR moves Claude's folder: the transcripts are read there, not in ~/.claude (N-12).
mv "$HOME/.claude" "$scratch/claude config"
[ "$(tokens --hours 0 --total)" = 0 ] || fail "read ~/.claude transcripts that are gone"
[ "$(CLAUDE_CONFIG_DIR="$scratch/claude config" tokens --hours 0 --total)" = 64000 ] ||
  fail "CLAUDE_CONFIG_DIR transcripts were not read"
mv "$scratch/claude config" "$HOME/.claude"
echo 'Claude token accounting passed'
