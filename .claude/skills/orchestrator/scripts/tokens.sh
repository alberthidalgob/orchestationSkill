#!/usr/bin/env bash
# tokens.sh: tokens spent by the sessions of an orchestrator workspace (references/context.md).
#
#   tokens.sh <workspace> [--hours N] [--also <folder>]... [--total]
#
# --total prints only the tokens read in the window, as one number (the usage check
# of references/context.md compares it with limits.usage.budget).
# Reads Claude Code's transcripts (~/.claude/projects/<folder with - for : \ />*)
# of the workspace, its subs and any --also folder (for example the worktrees
# folder of the workers), with their subagents. One row per session with calls
# in the window: model, calls, context of the last call and the largest, input
# read (fresh + cache), output. --hours limits to the last N hours (default 5,
# the usage window; 0 = everything).
# Only bash, find, grep, sed, awk, sort, date. Antigravity and Codex are not read yet.

usage() { echo "usage: tokens.sh <workspace> [--hours N] [--also <folder>]... [--total]" >&2; exit 2; }
[ $# -ge 1 ] || usage
ws=$(printf '%s' "$1" | tr '\\' '/'); shift
hours=5; also=(); total_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --hours) [ $# -ge 2 ] || usage; hours=$2; shift 2 ;;
    --also) [ $# -ge 2 ] || usage; also+=("$(printf '%s' "$2" | tr '\\' '/')"); shift 2 ;;
    --total) total_only=1; shift ;;
    *) usage ;;
  esac
done
case "$hours" in ''|*[!0-9]*) usage ;; esac
[ -f "$ws/.orchestrator.json" ] || { echo "tokens.sh: no .orchestrator.json in $ws" >&2; exit 1; }

projects="$HOME/.claude/projects"
[ -d "$projects" ] || { echo "tokens.sh: no Claude Code transcripts in $projects" >&2; exit 1; }

encode() { # C:/Git/x-y -> C--Git-x-y, as Claude Code names its project folders
  local p; p=$( (cd "$1" 2>/dev/null && (pwd -W 2>/dev/null || pwd)) || printf '%s' "$1")
  printf '%s' "$p" | sed 's#[:\\/._ ]#-#g'
}

since=""
if [ "$hours" -gt 0 ]; then
  since=$(date -u -d "-$hours hours" +%Y-%m-%dT%H:%M:%S 2>/dev/null) || since=""
fi

prefixes=("$(encode "$ws")"); for a in "${also[@]}"; do prefixes+=("$(encode "$a")"); done

rows=$(
  first=1
  for pre in "${prefixes[@]}"; do
    for d in "$projects/$pre" "$projects/$pre"-*; do
      [ -d "$d" ] || continue
      label=${d#"$projects/$pre"}; label=${label#-}
      if [ "$first" = 1 ]; then label=${label:-super}; label=$(printf '%s' "$label" | sed 's/^subs-/sub /')
      else label="worker ${label:-$pre}"; fi
      find "$d" -name '*.jsonl' 2>/dev/null | while read -r f; do
        who=$label; case "$f" in */subagents/*) who="$label · subagent" ;; esac
        grep '"usage"' "$f" 2>/dev/null | awk -v who="$who" -v since="$since" -v id="$(basename "$f" .jsonl | cut -c1-8)" '
          function num(k,   m) { if (match($0, "\"" k "\":[0-9]+")) { m = substr($0, RSTART, RLENGTH); sub(/.*:/, "", m); return m + 0 } return 0 }
          {
            ts = ""; if (match($0, /"timestamp":"[^"]+"/)) ts = substr($0, RSTART + 13, 19)
            if (since != "" && ts != "" && ts < since) next
            if (index($0, "\"model\":\"<synthetic>\"")) next   # local notices, not model calls
            if (match($0, /"model":"[^"]+"/)) { model = substr($0, RSTART + 9, RLENGTH - 10); sub(/^claude-/, "", model) }
            c = num("input_tokens") + num("cache_creation_input_tokens") + num("cache_read_input_tokens")
            calls++; read += c; out += num("output_tokens"); last = c; if (c > max) max = c
          }
          END { if (calls) printf "%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\n", who, id, model, calls, last, max, read, out }'
      done
    done
    first=0
  done | sort -t$'\t' -k7,7nr
)

if [ "$total_only" = 1 ]; then   # one number: tokens read in the window, for the usage check
  printf '%s\n' "$rows" | awk -F'\t' '{ s += $7 } END { printf "%d\n", s }'; exit 0
fi
[ -n "$rows" ] || { echo "No calls${since:+ in the last $hours h}."; exit 0; }

k() { awk -v n="$1" 'BEGIN { if (n >= 1000000) printf "%.1fM", n / 1e6; else printf "%dk", (n + 500) / 1000 }'; }
echo "Tokens${since:+ in the last $hours h} ($(date +%Y-%m-%d\ %H:%M))"
echo
echo "| Session | Id | Model | Calls | Context now | Context max | Read | Output |"
echo "|---|---|---|---:|---:|---:|---:|---:|"
total_read=0; total_out=0; total_calls=0
while IFS=$'\t' read -r who id model calls last max read out; do
  echo "| $who | $id | $model | $calls | $(k "$last") | $(k "$max") | $(k "$read") | $(k "$out") |"
  total_read=$((total_read + read)); total_out=$((total_out + out)); total_calls=$((total_calls + calls))
done <<< "$rows"
echo "| **Total** | | | **$total_calls** | | | **$(k $total_read)** | **$(k $total_out)** |"
exit 0
