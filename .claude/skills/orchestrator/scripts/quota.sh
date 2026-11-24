#!/usr/bin/env bash
# quota.sh: the one place that reads an agent's own usage limit, for launch.sh and
# continuation.sh (references/context.md, "When the usage limit stops everything").
#
#   quota.sh <provider> [--model M]
#
# Prints one line per limit that is still running: <used %> TAB <reset, epoch or -> TAB <what>.
# Exit 1, with the reason on stderr, when the provider's quota cannot be read here. A reset is
# printed only as the source gave it; an unknown reset is "-", never a guess.
# claude       ~/.claude/orchestrator-claude-limits, "<window> <used %> <resets_at>" per line,
#              written by statusline.sh from the status line's rate_limits. A window whose reset
#              has already passed is skipped (it has turned since).
# codex        rate_limits.primary of the newest Codex rollout of the last 5 hours.
# antigravity  `agy -p /usage` (no model call), "<group> TAB <limit> TAB <remaining>% TAB <reset>":
#              the group of --model (gemini* is "Gemini Models", any other "Claude and GPT
#              models"; with no --model, every group).

usage() { echo "usage: quota.sh <provider> [--model M]" >&2; exit 2; }
[ $# -ge 1 ] || usage
prov=$1; shift; model=""
case "${1:-}" in --model) [ $# -ge 2 ] || usage; model=$2 ;; "") ;; *) usage ;; esac

epoch_of() { case "$1" in ''|-) echo - ;; *[!0-9]*) date -d "$1" +%s 2>/dev/null || echo - ;; *) echo "$1" ;; esac; }
now=$(date +%s)

claude_limits() {
  local file="$HOME/.claude/orchestrator-claude-limits" window used reset
  [ -f "$file" ] || { echo "quota.sh: no $file (the status line has not seen Claude's rate_limits)" >&2; return 1; }
  while read -r window used reset; do
    [ -n "$used" ] || continue
    reset=$(epoch_of "$reset")
    [ "$reset" != - ] && [ "$reset" -le "$now" ] && continue
    printf '%s\t%s\t%s\n' "${used%%.*}" "$reset" "Claude's own $window limit"
  done < "$file"
}

codex_limits() {
  local rollout primary used reset
  [ -d "$HOME/.codex/sessions" ] &&
    rollout=$(find "$HOME/.codex/sessions" -name 'rollout-*.jsonl' -mmin -300 2>/dev/null | xargs -r ls -t 2>/dev/null | head -1)
  [ -n "${rollout:-}" ] || { echo "quota.sh: codex quota not read (no rollout in the last 5 h)" >&2; return 1; }
  primary=$(grep '"rate_limits"' "$rollout" | tail -1 | grep -o '"primary":{[^}]*}')
  used=$(printf '%s' "$primary" | grep -o '"used_percent":[0-9.]*' | sed 's/.*://; s/\..*//')
  reset=$(printf '%s' "$primary" | grep -o '"resets_at":[0-9]*' | sed 's/.*://')
  [ -n "$used" ] || { echo "quota.sh: codex quota not read (no rate_limits.primary in $rollout)" >&2; return 1; }
  printf '%s\t%s\t%s\n' "$used" "${reset:--}" "Codex's own quota"
}

antigravity_limits() {
  local report group lines
  command -v agy >/dev/null 2>&1 || { echo "quota.sh: antigravity quota not readable (no agy on the PATH)" >&2; return 1; }
  report=$(MSYS_NO_PATHCONV=1 timeout 60 agy -p /usage 2>/dev/null | tr -d '\r')
  case "$model" in *gemini*) group="Gemini Models" ;; "") group="" ;; *) group="Claude and GPT models" ;; esac
  lines=$(printf '%s\n' "$report" | awk -F'\t' -v grp="$group" '
    $3 ~ /^[0-9.]+%$/ && (grp == "" || $1 == grp) { print 100 - int($3) "\t" ($4 == "" ? "-" : $4) "\t" $1 ": " $2 }')
  [ -n "$lines" ] || { echo "quota.sh: antigravity quota not readable (agy -p /usage gave nothing)" >&2; return 1; }
  local used reset what
  while IFS=$'\t' read -r used reset what; do
    printf '%s\t%s\t%s\n' "$used" "$(epoch_of "$reset")" "Antigravity's own quota, $what"
  done <<< "$lines"
}

case "$prov" in
  claude) claude_limits ;;
  codex) codex_limits ;;
  antigravity) antigravity_limits ;;
  *) echo "quota.sh: $prov: its quota is not readable here" >&2; exit 1 ;;
esac
