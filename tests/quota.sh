#!/usr/bin/env bash
# Run with bash tests/quota.sh. All quota sources are fixtures under a temporary home.
set -eu
quota=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)/quota.sh
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home with spaces" AGY_MARKER="$scratch/agy-prompt"
export PATH="$scratch/bin:$PATH"
sessions="$HOME/.codex/sessions/2026"
limits="$HOME/.claude/orchestrator-claude-limits"
mkdir -p "$scratch/bin" "$HOME/.claude" "$sessions"

printf '%s\n' '#!/usr/bin/env bash' 'exit 99' > "$scratch/bin/orca"
cat > "$scratch/bin/agy" <<'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
  if [ "$arg" = -p ]; then : > "$AGY_MARKER"; fi
done
exit 1
EOF
chmod +x "$scratch/bin/orca" "$scratch/bin/agy"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
check() {
  local provider=$1 expected=$2 actual
  actual=$(bash "$quota" "$provider") || fail "$provider quota could not be read"
  [ "$actual" = "$expected" ] || fail "$provider output: $actual"
}
check_error() {
  local expected_status=$1 reason=$2 status=0
  shift 2
  bash "$quota" "$@" > "$scratch/out" 2> "$scratch/err" || status=$?
  [ "$status" = "$expected_status" ] && [ ! -s "$scratch/out" ] && grep -Fqx "$reason" "$scratch/err" ||
    fail "expected exit $expected_status and '$reason', got $status: $(cat "$scratch/err")"
}
set_mtime() {
  touch -d "@$1" "$2" 2>/dev/null || touch -t "$(date -r "$1" +%Y%m%d%H%M.%S)" "$2"
}

now=$(date +%s)
past=$((now - 3600))
future=$((now + 7200))

# T4: a known reset in the past is dropped for either kind and provider.
printf 'five_hour 99 %s\r\nseven_day 40.9 %s\r\n' "$past" "$future" > "$limits"
weekly=$(printf "40\t%s\tlong\tClaude's own seven_day limit" "$future")
check claude "$weekly"
newest="$sessions/rollout-a.jsonl"
printf '{"rate_limits":{"primary":{"used_percent":17,"resets_at":%s},"secondary":{"used_percent":99,"resets_at":%s}}}\r\n' \
  "$future" "$past" > "$newest"
primary=$(printf "17\t%s\tshort\tCodex's own quota" "$future")
check codex "$primary"

# T5: paths with spaces, the last rate_limits record, and mtime over filename order.
printf '{"rate_limits":{"primary":{"used_percent":99}}}\r\n' > "$newest"
printf '{"payload":{"rate_limits": {"primary": { "used_percent": 17.8, "resets_at": %s, "resets_in_seconds": 0 }, "secondary": {"used_percent": 26.5}}}}\r\n' \
  "$future" >> "$newest"
printf '{"payload":{"other_event":true}}\r\n' >> "$newest"
older="$sessions/rollout-z.jsonl"
printf '{"rate_limits":{"primary":{"used_percent":99}}}\n' > "$older"
set_mtime "$past" "$older"
set_mtime "$((now - 120))" "$newest"
secondary=$(printf "26\t-\tlong\tCodex's own secondary quota")
check codex "$primary"$'\n'"$secondary"

# A relative reset is anchored to the rollout mtime, including when it has passed.
printf '{"rate_limits":{"primary":{"used_percent":99,"resets_in_seconds":30},"secondary":{"used_percent":27.5,"resets_in_seconds":3600}}}\n' > "$newest"
mtime=$((now - 300))
set_mtime "$mtime" "$newest"
check codex "$(printf "27\t%s\tlong\tCodex's own secondary quota" "$((mtime + 3600))")"
set_mtime "$((now - 21600))" "$newest"
set_mtime "$((now - 21600))" "$older"
check_error 1 'quota.sh: codex quota not read (no rollout in the last 5 h)' codex

# T6: the same Claude source can be stale for one window and fresh for another.
printf 'five_hour 98 %s\r\nseven_day 40.9 %s\r\nother_window 31 -\r' "$future" "$future" > "$limits"
other=$(printf "31\t-\tlong\tClaude's own other_window limit")
check claude "$(printf "98\t%s\tshort\tClaude's own five_hour limit\n%s\n%s" "$future" "$weekly" "$other")"
set_mtime "$((now - 21600))" "$limits"
check claude "$weekly"$'\n'"$other"
mtime=$((now - 691200))
set_mtime "$mtime" "$limits"
written=$(date -u -d "@$mtime" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$mtime" +%Y-%m-%dT%H:%M:%SZ)
check_error 1 "quota.sh: claude limits file is stale (written $written). A Claude Code terminal with the skill's status line refreshes it." claude

if grep -qw xargs "$quota"; then fail 'quota.sh uses xargs'; fi
check_error 1 'quota.sh: antigravity quota not readable without a model turn' antigravity --model claude-x
[ ! -e "$AGY_MARKER" ] || fail 'antigravity started a prompt'
check_error 2 'usage: quota.sh <provider> [--model M]' codex --model

# The summary skips expired windows and reports the highest active usage.
printf 'five_hour 99 %s\r\nseven_day 90 %s\r\nother_window 92 %s\r\n' "$past" "$((future + 60))" "$future" > "$limits"
printf '{"rate_limits":{"primary":{"used_percent":18},"secondary":{"used_percent":89}}}\r\n' > "$newest"
reset=$(date -u -d "@$future" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$future" +%Y-%m-%dT%H:%M:%SZ)
expected=$(printf 'claude\tlow 92%% resets %s\ncodex\tok 89%%\nantigravity\tunknown (antigravity quota not readable without a model turn)' "$reset")
check --all "$expected"

# Only top-level tier keys extend the list, even if a built-in also has tiers.
folder="$scratch/workspace with spaces"
mkdir -p "$folder"
printf '%s\r\n' '{"agents":{"tiers":{"ignored":{}}},' ' "tiers":{"claude":{},"opencode":{"light":{"model":"oss"}},"cursor":{}}}' > "$folder/.orchestrator.json"
extra=$(printf '\nopencode\tunknown (opencode: its quota is not readable here)\ncursor\tunknown (cursor: its quota is not readable here)')
[ "$(bash "$quota" --all "$folder"$'\r')" = "$expected$extra" ] || fail 'configured providers in quota summary'
check_error 2 'usage: quota.sh --all [<folder>]' --all "$folder" extra

# A high reading still marks a provider low when it gives no reset time.
printf 'five_hour 90 -\r\n' > "$limits"
printf '{"rate_limits":{"primary":{"used_percent":100,"resets_at":%s}}}\r\n' "$past" > "$newest"
check --all "$(printf 'claude\tlow 90%% resets unknown\ncodex\tok 0%%\nantigravity\tunknown (antigravity quota not readable without a model turn)')"
set_mtime "$((now - 21600))" "$newest"
check --all "$(printf 'claude\tlow 90%% resets unknown\ncodex\tunknown (codex quota not read (no rollout in the last 5 h))\nantigravity\tunknown (antigravity quota not readable without a model turn)')"
[ ! -e "$AGY_MARKER" ] || fail 'quota summary started an antigravity prompt'

echo 'Quota tests passed'
