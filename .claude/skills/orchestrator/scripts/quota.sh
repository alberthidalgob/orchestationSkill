#!/usr/bin/env bash
# quota.sh: the one place that reads an agent's own usage limit, for launch.sh and
# continuation.sh (references/usage-limits.md, "When the usage limit stops everything").
#
#   quota.sh <provider> [--model M]
#   quota.sh --all [<folder>]
#
# Prints one line per running window: <used %> TAB <reset epoch or -> TAB <kind> TAB <what>.
# Usage is an integer percent used. The kind is short or long. Passed resets and stale
# windows are skipped. Exit 1 with the reason on stderr if quota is unreadable, 2 on bad usage.
# claude       ${CLAUDE_CONFIG_DIR:-~/.claude}/orchestrator-claude-limits, "<window> <used %> <resets_at>" per line,
#              written by statusline.sh. five_hour is short; all other windows are long.
#              The five-hour reading expires after 5 hours; long readings expire after 7 days.
# codex        rate_limits.primary (short) and secondary (long) of the newest rollout in the
#              last 5 hours. A relative reset is measured from the rollout's modification time.
# antigravity  No model-free quota source is available.
# --all prints <provider> TAB <state> for the built-in providers and any agents in
# the folder's tiers block. It exits 0 even when a provider's quota is unknown.

usage() { echo "usage: quota.sh <provider> [--model M]" >&2; exit 2; }
all_usage() { echo 'usage: quota.sh --all [<folder>]' >&2; exit 2; }

now=$(date +%s)
mtime_of() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }
iso_utc() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
reset_passed() { [ "$1" != - ] && [ "$1" -le "$now" ]; }

epoch_of() {
  case "$1" in
    ''|-) echo - ;;
    *[!0-9]*)
      local iso
      date -d "$1" +%s 2>/dev/null && return
      iso=$(printf '%s\n' "$1" | sed -E 's/\.[0-9]+//; s/Z$/+0000/; s/([+-][0-9]{2}):([0-9]{2})$/\1\2/')
      date -j -u -f '%Y-%m-%dT%H:%M:%S%z' "$iso" +%s 2>/dev/null || echo - ;;
    *) echo "$1" ;;
  esac
}

claude_limits() {
  local file="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/orchestrator-claude-limits" mtime age line window used reset kind
  local read_window=0 printed=0
  [ -f "$file" ] || { echo "quota.sh: no $file (the status line has not seen Claude's rate_limits)" >&2; return 1; }
  mtime=$(mtime_of "$file") && [ -r "$file" ] || { echo "quota.sh: cannot read $file" >&2; return 1; }
  age=$((now - mtime))

  while [ "$age" -le 604800 ] && { read -r line || [ -n "$line" ]; }; do
    read -r window used reset <<< "${line//$'\r'/}"
    used=${used%%.*}
    case "$used" in ''|*[!0-9]*) continue ;; esac
    read_window=1
    kind=long
    if [ "$window" = five_hour ]; then
      [ "$age" -le 18000 ] || continue
      kind=short
    fi
    reset=$(epoch_of "$reset")
    reset_passed "$reset" && continue
    printf '%s\t%s\t%s\t%s\n' "$used" "$reset" "$kind" "Claude's own $window limit"
    printed=1
  done < "$file"

  if [ "$printed" = 0 ] && [ "$age" -gt 18000 ]; then
    echo "quota.sh: claude limits file is stale (written $(iso_utc "$mtime")). A Claude Code terminal with the skill's status line refreshes it." >&2
    return 1
  fi
  [ "$read_window" = 1 ] || { echo "quota.sh: no Claude usage readings in $file" >&2; return 1; }
}

newest_rollout() {
  local sessions=$1 path mtime
  if find "$sessions" -prune -printf '' >/dev/null 2>&1; then
    find "$sessions" -type f -name 'rollout-*.jsonl' -mmin -300 -printf '%T@ %p\n' 2>/dev/null
  else
    while IFS= read -r path; do
      mtime=$(mtime_of "$path") || continue
      printf '%s %s\n' "$mtime" "$path"
    done < <(find "$sessions" -type f -name 'rollout-*.jsonl' -mmin -300 -print 2>/dev/null)
  fi | sort -rn | head -1
}

codex_limits() {
  local sessions="$HOME/.codex/sessions" newest="" rollout mtime limits window fields used reset seconds kind what
  local read_window=0
  [ ! -d "$sessions" ] || newest=$(newest_rollout "$sessions")
  [ -n "$newest" ] || { echo "quota.sh: codex quota not read (no rollout in the last 5 h)" >&2; return 1; }
  rollout=${newest#* }
  mtime=${newest%% *}; mtime=${mtime%%.*}
  limits=$(grep -E '"rate_limits"[[:blank:]]*:' "$rollout" 2>/dev/null | tail -1 | tr -d '\r')

  for window in primary secondary; do
    fields=$(printf '%s\n' "$limits" | sed -nE "s/.*\"$window\"[[:blank:]]*:[[:blank:]]*\{([^}]*)\}.*/\1/p")
    used=$(printf '%s\n' "$fields" | sed -nE 's/.*"used_percent"[[:blank:]]*:[[:blank:]]*([0-9]+).*/\1/p')
    [ -n "$used" ] || continue
    read_window=1
    reset=$(printf '%s\n' "$fields" | sed -nE 's/.*"resets_at"[[:blank:]]*:[[:blank:]]*([0-9]+).*/\1/p')
    if [ -z "$reset" ]; then
      seconds=$(printf '%s\n' "$fields" | sed -nE 's/.*"resets_in_seconds"[[:blank:]]*:[[:blank:]]*([0-9]+).*/\1/p')
      [ -z "$seconds" ] || reset=$((mtime + seconds))
    fi
    reset=${reset:--}
    reset_passed "$reset" && continue
    case "$window" in
      primary) kind=short; what="Codex's own quota" ;;
      secondary) kind=long; what="Codex's own secondary quota" ;;
    esac
    printf '%s\t%s\t%s\t%s\n' "$used" "$reset" "$kind" "$what"
  done
  [ "$read_window" = 1 ] || { echo "quota.sh: codex quota not read (no usable primary or secondary in $rollout)" >&2; return 1; }
}

read_provider() {
  case "$1" in
    claude) claude_limits ;;
    codex) codex_limits ;;
    antigravity) echo "quota.sh: antigravity quota not readable without a model turn" >&2; return 1 ;;
    *) echo "quota.sh: $1: its quota is not readable here" >&2; return 1 ;;
  esac
}

all_limits() {
  local folder here config extra provider readings highest reset used window_reset
  local providers=(claude codex antigravity)
  [ "$#" -le 1 ] || all_usage
  if [ "$#" -eq 1 ]; then
    folder=${1%$'\r'}; folder=${folder//\\//}
    [ -n "$folder" ] && [ -d "$folder" ] || all_usage
    config="$folder/.orchestrator.json"
    if [ -e "$config" ]; then
      here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
      extra=$(awk -f "$here/json-fields.awk" "$config") || all_usage
      while IFS= read -r provider; do
        [ -z "$provider" ] || providers+=("$provider")
      done < <(awk -F '\t' '$1 ~ /^\/tiers\/[^/]+$/ {
        provider = substr($1, 8)
        if (provider !~ /^(claude|codex|antigravity)$/ && !seen[provider]++) print provider
      }' <<< "$extra")
    fi
  fi

  for provider in "${providers[@]}"; do
    if readings=$(read_provider "$provider" 2>&1); then
      highest=0; reset=-
      while IFS=$'\t' read -r used window_reset _; do
        if [ -n "$used" ] && [ "$used" -gt "$highest" ]; then
          highest=$used; reset=$window_reset
        fi
      done <<< "$readings"
      if [ "$highest" -ge 90 ]; then
        if [ "$reset" = - ]; then reset=unknown; else reset=$(iso_utc "$reset"); fi
        printf '%s\tlow %s%% resets %s\n' "$provider" "$highest" "$reset"
      else
        printf '%s\tok %s%%\n' "$provider" "$highest"
      fi
    else
      readings=${readings//$'\r'/}
      printf '%s\tunknown (%s)\n' "$provider" "${readings#quota.sh: }"
    fi
  done
}

[ $# -ge 1 ] || usage
prov=$1; shift
if [ "$prov" = --all ]; then all_limits "$@"; exit $?; fi
[ $# -eq 0 ] || { [ $# -eq 2 ] && [ "$1" = --model ] && [ -n "$2" ]; } || usage
read_provider "$prov"
