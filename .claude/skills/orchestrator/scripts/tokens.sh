#!/usr/bin/env bash
# tokens.sh: tokens spent by the sessions of an orchestrator workspace (references/context.md).
#
#   tokens.sh <workspace> [--hours N] [--also <folder>]... [--total | --oldest]
#
# --total prints only the Claude tokens read in the window, as one number (the usage check
# of references/context.md compares it with limits.usage.budget, a Claude budget: Codex rows
# are left out, Codex has its own quota). --oldest prints the UTC time of the oldest Claude
# call in the window, from which launch.sh works out when the window turns.
# Reads Claude Code's transcripts (~/.claude/projects/<folder with - for : \ />*)
# of the workspace, its subs and any --also folder (for example the worktrees
# folder of the workers), with their subagents. One row per session with calls
# in the window: model, calls, context of the last call and the largest, input
# read (fresh + cache), the share of it read from the cache, output.
# Also reads Codex's rollouts (~/.codex/sessions/**/rollout-*.jsonl) whose cwd is
# the workspace, a sub or an --also folder: one call per token_count event, from
# its last_token_usage (Codex's input_tokens already includes the cached part).
# And Antigravity's conversations (~/.gemini/antigravity-cli): history.jsonl ties each
# conversationId to the folder it ran in, and its brain/<id>/.system_generated/logs/transcript.jsonl
# has one PLANNER_RESPONSE line per call (input_tokens leaves out cache_read_tokens: read is
# both). A conversation whose history line has no conversationId (some agy starts write none)
# cannot be tied to a folder and is not counted.
# --total and --oldest count Claude only: Codex and Antigravity have their own quotas.
# --hours limits to the last N hours (default 5, the usage window; 0 = everything).
# Only bash, find, grep, sed, awk, sort, date.

usage() { echo "usage: tokens.sh <workspace> [--hours N] [--also <folder>]... [--total | --oldest]" >&2; exit 2; }
[ $# -ge 1 ] || usage
ws=$(printf '%s' "$1" | tr '\\' '/'); shift
hours=5; also=(); total_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --hours) [ $# -ge 2 ] || usage; hours=$2; shift 2 ;;
    --also) [ $# -ge 2 ] || usage; also+=("$(printf '%s' "$2" | tr '\\' '/')"); shift 2 ;;
    --total) total_only=1; shift ;;
    --oldest) total_only=2; shift ;;
    *) usage ;;
  esac
done
case "$hours" in ''|*[!0-9]*) usage ;; esac
[ -f "$ws/.orchestrator.json" ] || { echo "tokens.sh: no .orchestrator.json in $ws" >&2; exit 1; }

projects="$HOME/.claude/projects"

encode() { # C:/Git/x-y -> C--Git-x-y, as Claude Code names its project folders
  local p; p=$( (cd "$1" 2>/dev/null && (pwd -W 2>/dev/null || pwd)) || printf '%s' "$1")
  printf '%s' "$p" | sed 's#[:\\/._ ]#-#g'
}
winpath() { # the folder as Codex writes its cwd, lower case, forward slashes
  local p; p=$( (cd "$1" 2>/dev/null && (pwd -W 2>/dev/null || pwd)) || printf '%s' "$1")
  printf '%s' "$p" | tr '\\' '/' | tr 'A-Z' 'a-z'
}

since=""
if [ "$hours" -gt 0 ]; then
  since=$(date -u -d "-$hours hours" +%Y-%m-%dT%H:%M:%S 2>/dev/null) || since=""
fi

prefixes=("$(encode "$ws")"); for a in "${also[@]}"; do prefixes+=("$(encode "$a")"); done

claude_rows() {
  [ -d "$projects" ] || return 0
  local first=1 pre d label f who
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
            calls++; read += c; cached += num("cache_read_input_tokens"); out += num("output_tokens"); last = c; if (c > max) max = c
            if (ts != "" && (ft == "" || ts < ft)) ft = ts
          }
          END { if (calls) printf "%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%s\n", who, id, model, calls, last, max, read, cached, out, ft }'
      done
    done
    first=0
  done
}

codex_rows() {
  local d="$HOME/.codex/sessions"; [ -d "$d" ] || return 0
  local roots=("$(winpath "$ws")") a f cwd who i r rest age=()
  for a in "${also[@]}"; do roots+=("$(winpath "$a")"); done
  [ "$hours" -gt 0 ] && age=(-mmin "-$((hours * 60 + 60))")   # a rollout written in the window
  find "$d" -name 'rollout-*.jsonl' "${age[@]}" 2>/dev/null | while read -r f; do
    cwd=$(head -c 20000 "$f" | grep -m1 -o '"cwd":"[^"]*"' | sed 's/^"cwd":"//; s/"$//; s#\\\\#/#g' | tr 'A-Z' 'a-z')
    [ -n "$cwd" ] || continue
    who=""
    for i in "${!roots[@]}"; do
      r=${roots[$i]}
      case "$cwd" in "$r"|"$r"/*) ;; *) continue ;; esac
      rest=${cwd#"$r"}; rest=${rest#/}
      if [ "$i" = 0 ]; then
        case "$rest" in "") who=super ;; subs/*) who=${rest#subs/}; who="sub ${who%%/*}" ;; *) who="super ($rest)" ;; esac
      else who="worker ${rest:-${r##*/}}"; fi
      break
    done
    [ -n "$who" ] || continue
    grep -E '"turn_context"|"token_count"' "$f" | awk -v who="$who · codex" -v since="$since" \
      -v id="$(basename "$f" .jsonl | sed -E 's/^rollout-[0-9T-]{19}-//' | cut -c1-8)" '
      function num(s, k,   m) { if (match(s, "\"" k "\":[0-9]+")) { m = substr(s, RSTART, RLENGTH); sub(/.*:/, "", m); return m + 0 } return 0 }
      /"turn_context"/ { if (match($0, /"model":"[^"]+"/)) model = substr($0, RSTART + 9, RLENGTH - 10); next }
      {
        ts = ""; if (match($0, /"timestamp":"[^"]+"/)) ts = substr($0, RSTART + 13, 19)
        if (since != "" && ts != "" && ts < since) next
        i = index($0, "\"last_token_usage\""); if (!i) next
        tot = num(substr($0, 1, i), "total_tokens"); if (tot == prev) next; prev = tot   # the same event repeated
        l = substr($0, i); c = num(l, "input_tokens")
        calls++; read += c; cached += num(l, "cached_input_tokens"); out += num(l, "output_tokens"); last = c; if (c > max) max = c
      }
      END { if (calls) printf "%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d\n", who, id, model, calls, last, max, read, cached, out }'
  done
}

who_of() { # who_of <cwd, lower case, forward slashes> <roots...>: the row label, or nothing
  local cwd=$1 i=0 r rest who; shift
  for r in "$@"; do
    case "$cwd" in "$r"|"$r"/*)
      rest=${cwd#"$r"}; rest=${rest#/}
      if [ "$i" = 0 ]; then
        case "$rest" in "") who=super ;; subs/*) who=${rest#subs/}; who="sub ${who%%/*}" ;; *) who="super ($rest)" ;; esac
      else who="worker ${rest:-${r##*/}}"; fi
      printf '%s' "$who"; return ;;
    esac
    i=$((i + 1))
  done
}

agy_rows() { # Antigravity: history.jsonl ties a conversation to its folder; its transcript has the calls
  local base="$HOME/.gemini/antigravity-cli"; [ -f "$base/history.jsonl" ] || return 0
  local roots=("$(winpath "$ws")") a c w who t
  for a in "${also[@]}"; do roots+=("$(winpath "$a")"); done
  grep -o '"workspace":"[^"]*","conversationId":"[^"]*"' "$base/history.jsonl" | sort -u |
  sed 's/^"workspace":"//; s/","conversationId":"/\t/; s/"$//' | while IFS=$'\t' read -r w c; do
    t="$base/brain/$c/.system_generated/logs/transcript.jsonl"; [ -f "$t" ] || continue
    w=$(printf '%s' "$w" | sed 's#\\\\#/#g' | tr 'A-Z' 'a-z')
    who=$(who_of "$w" "${roots[@]}"); [ -n "$who" ] || continue
    grep '"type":"PLANNER_RESPONSE"' "$t" | awk -v who="$who · antigravity" -v since="$since" -v id="${c:0:8}" '
      function num(k,   m) { if (match($0, "\"" k "\":[0-9]+")) { m = substr($0, RSTART, RLENGTH); sub(/.*:/, "", m); return m + 0 } return 0 }
      {
        ts = ""; if (match($0, /"created_at":"[^"]+"/)) ts = substr($0, RSTART + 14, 19)
        if (since != "" && ts != "" && ts < since) next
        if (match($0, /"model":"[^"]+"/)) model = substr($0, RSTART + 9, RLENGTH - 10)
        c = num("input_tokens") + num("cache_read_tokens")   # input_tokens leaves the cached part out
        calls++; read += c; cached += num("cache_read_tokens"); out += num("output_tokens"); last = c; if (c > max) max = c
      }
      END { if (calls) printf "%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d\n", who, id, model, calls, last, max, read, cached, out }'
  done
}

rows=$( { claude_rows; codex_rows; agy_rows; } | sort -t$'\t' -k7,7nr )

if [ "$total_only" = 1 ]; then   # one number: Claude tokens read in the window, for the usage check
  printf '%s\n' "$rows" | awk -F'\t' '$1 !~ / · (codex|antigravity)$/ { s += $7 } END { printf "%d\n", s }'; exit 0
fi
if [ "$total_only" = 2 ]; then   # the oldest Claude call in the window (UTC), for the resume time
  printf '%s\n' "$rows" | awk -F'\t' '$1 !~ / · (codex|antigravity)$/ && $10 != "" { if (o == "" || $10 < o) o = $10 } END { if (o != "") print o }'; exit 0
fi
[ -n "$rows" ] || { echo "No calls${since:+ in the last $hours h}."; exit 0; }

k() { awk -v n="$1" 'BEGIN { if (n >= 1000000) printf "%.1fM", n / 1e6; else printf "%dk", (n + 500) / 1000 }'; }
pct() { awk -v a="$1" -v b="$2" 'BEGIN { if (b > 0) printf "%d%%", 100 * a / b; else print "-" }'; }
echo "Tokens${since:+ in the last $hours h} ($(date +%Y-%m-%d\ %H:%M))"
echo
echo "| Session | Id | Model | Calls | Context now | Context max | Read | From cache | Output |"
echo "|---|---|---|---:|---:|---:|---:|---:|---:|"
total_read=0; total_cached=0; total_out=0; total_calls=0
while IFS=$'\t' read -r who id model calls last max read cached out _first; do
  echo "| $who | $id | $model | $calls | $(k "$last") | $(k "$max") | $(k "$read") | $(pct "$cached" "$read") | $(k "$out") |"
  total_read=$((total_read + read)); total_cached=$((total_cached + cached)); total_out=$((total_out + out)); total_calls=$((total_calls + calls))
done <<< "$rows"
echo "| **Total** | | | **$total_calls** | | | **$(k $total_read)** | **$(pct $total_cached $total_read)** | **$(k $total_out)** |"
exit 0
