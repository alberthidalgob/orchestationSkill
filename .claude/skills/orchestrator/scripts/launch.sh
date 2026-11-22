#!/usr/bin/env bash
# launch.sh: start a sub or a worker only within the usage check (references/context.md,
# "When the usage limit stops everything").
#
#   launch.sh <your folder> [--essential] <orca orchestration worker-start arguments...>
#
# Before the start it reads limits.usage of the super's .orchestrator.json (the nearest
# one with "level": "super", walking up from <your folder>):
#   { "window_hours": 5, "budget": <tokens read>, "worktrees": "<folder>" }
# and the tokens read in the window (scripts/tokens.sh --total, with --also worktrees).
#   below 80 %   the start goes on;
#   from 80 %    only with --essential (needed to finish the open step);
#   from 95 %    refused, whatever the flag.
# With --agent codex it also reads the provider's own quota from the newest Codex
# rollout (rate_limits.primary.used_percent and resets_at) and applies the same steps.
# A budget of null or no limits.usage turns the token check off.
# Starts are taken one at a time (a lock in the super's state/), so two starts at
# once do not both pass on the same reading. The start itself runs through orca.sh,
# which writes its debug line. Exit 3 = refused by the check; otherwise orca's code.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: launch.sh <your folder> [--essential] <worker-start arguments...>" >&2; exit 2; }
[ $# -ge 2 ] || usage
dir=$(printf '%s' "$1" | tr '\\' '/'); shift
essential=0; [ "$1" = "--essential" ] && { essential=1; shift; }
[ $# -ge 1 ] || usage

flat() { tr -d '\r\n' < "$1"; }
ws=""; d=$dir
while [ -n "$d" ] && [ "$d" != "/" ] && [ "$d" != "." ]; do
  if [ -f "$d/.orchestrator.json" ] && flat "$d/.orchestrator.json" | grep -q '"level" *: *"super"'; then ws=$d; break; fi
  p=$(dirname "$d"); [ "$p" = "$d" ] && break; d=$p
done
[ -n "$ws" ] || { echo "launch.sh: no super .orchestrator.json above $dir" >&2; exit 1; }

u=$(flat "$ws/.orchestrator.json" | grep -o '"usage" *: *{[^}]*}')
num() { printf '%s' "$u" | grep -o "\"$1\" *: *[0-9][0-9]*" | grep -o '[0-9]*$'; }
str() { printf '%s' "$u" | grep -o "\"$1\" *: *\"[^\"]*\"" | sed 's/.*: *"//; s/"$//'; }
budget=$(num budget); hours=$(num window_hours); hours=${hours:-5}; wt=$(str worktrees)

agent=""; prev=""
for a in "$@"; do [ "$prev" = "--agent" ] && agent=$a; prev=$a; done

lock="$ws/state/.launch.lock"; mkdir -p "$ws/state"
# a lock older than 10 minutes is a crashed start's: take it
find "$ws/state" -maxdepth 1 -name .launch.lock -mmin +10 -exec rmdir {} + 2>/dev/null
for _ in $(seq 1 60); do mkdir "$lock" 2>/dev/null && break; sleep 1; done
[ -d "$lock" ] || { echo "launch.sh: another start holds $lock for over a minute" >&2; exit 1; }
trap 'rmdir "$lock" 2>/dev/null' EXIT

verdict() { # verdict <what> <percent>: 0 go, 3 refused
  local what=$1 p=$2
  if [ "$p" -ge 95 ]; then
    echo "launch.sh: refused: $what at $p % (from 95 %, nothing new starts until the window turns; write down where you are, commit, and schedule the resume)."; return 3
  elif [ "$p" -ge 80 ] && [ "$essential" = 0 ]; then
    echo "launch.sh: refused: $what at $p % (from 80 %, only a start needed to finish the open step: pass --essential; tell the user once, with tokens.sh's table)."; return 3
  fi
  return 0
}

notes=()
if [ -n "$budget" ] && [ "$budget" -gt 0 ]; then
  args=("$ws" --hours "$hours" --total); [ -n "$wt" ] && args+=(--also "$wt")
  used=$(bash "$here/tokens.sh" "${args[@]}" 2>/dev/null); used=${used:-0}
  p=$(( used * 100 / budget ))
  verdict "tokens read in the window ($hours h), $used of $budget," "$p" || exit 3
  notes+=("budget $p %")
fi

if [ "$agent" = codex ] && [ -d "$HOME/.codex/sessions" ]; then
  f=$(find "$HOME/.codex/sessions" -name 'rollout-*.jsonl' -mmin -300 2>/dev/null | xargs -r ls -t 2>/dev/null | head -1)
  if [ -n "$f" ]; then
    rl=$(grep '"rate_limits"' "$f" | tail -1 | grep -o '"primary":{[^}]*}')
    cp=$(printf '%s' "$rl" | grep -o '"used_percent":[0-9.]*' | sed 's/.*://; s/\..*//')
    rs=$(printf '%s' "$rl" | grep -o '"resets_at":[0-9]*' | sed 's/.*://')
    if [ -n "$cp" ]; then
      at=$( [ -n "$rs" ] && date -d "@$rs" +"%Y-%m-%d %H:%M" 2>/dev/null )
      verdict "Codex's own quota${at:+ (resets $at)}" "$cp" || exit 3
      notes+=("codex quota $cp %")
    fi
  fi
fi

[ ${#notes[@]} -gt 0 ] && echo "usage check: ${notes[*]}"
bash "$here/orca.sh" "$dir" orchestration worker-start "$@"
