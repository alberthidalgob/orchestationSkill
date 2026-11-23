#!/usr/bin/env bash
# launch.sh: start a sub or a worker only within the usage check (references/context.md,
# "When the usage limit stops everything").
#
#   launch.sh <your folder> [--essential] [--no-resume] [--provider P] <worker-start arguments...>
#
# Each agent has its own limit and its own reset, so a start is checked only against the
# limit of its own provider: a Claude limit never blocks a Codex or Antigravity start, and the
# other way round. The provider is --agent's value; a start with no --agent (the next task in an
# open sub's terminal, --terminal) is claude unless --provider says otherwise.
#   below 80 %   the start goes on;
#   from 80 %    only with --essential (needed to finish the open step);
#   from 95 %    refused, whatever the flag.
# claude       limits.usage of the super's .orchestrator.json (the nearest one with "level":
#              "super", walking up from <your folder>):
#                { "window_hours": 5, "budget": <tokens read>, "worktrees": "<folder>" }
#              against the Claude tokens read in the window (scripts/tokens.sh --total, with
#              --also worktrees); and Claude's own 5-hour and weekly limits as the status line
#              last saw them (~/.claude/orchestrator-claude-limits, written by statusline.sh).
#              A budget of null or no limits.usage turns the token check off.
# codex        its own quota, from the newest Codex rollout (rate_limits.primary).
# antigravity  its own quota, from `agy -p /usage` (no model call): the group of --model
#              (gemini* is "Gemini Models", any other "Claude and GPT models"; with no --model,
#              the group with the least left). If it cannot be read, the start goes on with a
#              note, and a limit hit mid-work is resumed as context.md says.
# any other    not checked (its quota is not readable here), with a note.
# A refused start prints "resume-at: <ISO time, UTC>" (the limit's reset plus 5 minutes; for the
# token budget, the oldest call in the window plus window_hours) and queues itself for that
# time with scripts/resume.sh --provider P, which keeps one queue and one Orca automation per
# provider. --no-resume only prints the time (for a test or a dry run).
# Starts are taken one at a time (a lock in the super's state/), so two starts at
# once do not both pass on the same reading. The start itself runs through orca.sh,
# which writes its debug line. Exit 3 = refused by the check; otherwise orca's code.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: launch.sh <your folder> [--essential] [--no-resume] [--provider P] <worker-start arguments...>" >&2; exit 2; }
[ $# -ge 2 ] || usage
dir=$(printf '%s' "$1" | tr '\\' '/'); shift
essential=0; noresume=0; prov=""
while :; do
  case "$1" in
    --essential) essential=1; shift ;;
    --no-resume) noresume=1; shift ;;
    --provider) [ $# -ge 2 ] || usage; prov=$2; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || usage
start=("$@")   # the worker-start arguments, to queue this same start for the resume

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

agent=""; model=""; prev=""
for a in "$@"; do
  [ "$prev" = "--agent" ] && agent=$a
  [ "$prev" = "--model" ] && model=$a
  prev=$a
done
prov=${prov:-${agent:-claude}}

lock="$ws/state/.launch.lock"; mkdir -p "$ws/state"
acquired=0
for _ in $(seq 1 60); do
  if mkdir "$lock" 2>/dev/null; then acquired=1; break; fi
  sleep 1
done
[ "$acquired" = 1 ] || { echo "launch.sh: timed out acquiring $lock" >&2; exit 1; }
trap 'rmdir "$lock" 2>/dev/null' EXIT
trap 'exit 1' HUP INT TERM

verdict() { # verdict <what> <percent>: 0 go, 3 refused
  local what=$1 p=$2
  if [ "$p" -ge 95 ]; then
    echo "launch.sh: refused: $what at $p % (from 95 %, nothing new starts on $prov until its limit resets; this start is queued for resume-at below: write down where you are and commit)."; return 3
  elif [ "$p" -ge 80 ] && [ "$essential" = 0 ]; then
    echo "launch.sh: refused: $what at $p % (from 80 %, only a start needed to finish the open step: pass --essential; tell the user once, with tokens.sh's table)."; return 3
  fi
  return 0
}

refused() { # refused <resume epoch>: print the resume time, queue this start for it, exit 3
  local iso; iso=$(date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ)
  if [ -n "${ORCHESTRATOR_RESUME_QUOTA:-}" ]; then
    printf '%s\n' "$iso" > "$ORCHESTRATOR_RESUME_QUOTA" || exit 1
    echo "resume-at: $iso"
  elif [ "$noresume" = 1 ]; then echo "resume-at: $iso"
  else
    local again=(bash "$here/launch.sh" "$dir"); [ "$essential" = 1 ] && again+=(--essential)
    [ "$prov" = "${agent:-claude}" ] || again+=(--provider "$prov")
    bash "$here/resume.sh" "$ws" --provider "$prov" "$iso" "${again[@]}" "${start[@]}" || echo "resume-at: $iso"
  fi
  exit 3
}

epoch_of() { case "$1" in ''|-) ;; *[!0-9]*) date -d "$1" +%s 2>/dev/null ;; *) echo "$1" ;; esac; }
when() { date -d "@$1" +"%Y-%m-%d %H:%M"; }
now=$(date +%s)
notes=()

case "$prov" in
claude)
  if [ -n "$budget" ] && [ "$budget" -gt 0 ]; then
    args=("$ws" --hours "$hours" --total); [ -n "$wt" ] && args+=(--also "$wt")
    used=$(bash "$here/tokens.sh" "${args[@]}" 2>/dev/null); used=${used:-0}
    p=$(( used * 100 / budget ))
    if ! verdict "Claude tokens read in the window ($hours h), $used of $budget," "$p"; then
      o=$(bash "$here/tokens.sh" "${args[@]/--total/--oldest}" 2>/dev/null)
      if [ -n "$o" ]; then re=$(( $(date -u -d "${o/T/ } UTC" +%s) + hours * 3600 + 300 )); else re=$(( now + hours * 3600 )); fi
      refused "$re"
    fi
    notes+=("budget $p %")
  fi
  lf="$HOME/.claude/orchestrator-claude-limits"
  if [ -f "$lf" ]; then
    while read -r w p r; do
      [ -n "$p" ] || continue
      re=$(epoch_of "$r")
      [ -n "$re" ] && [ "$re" -le "$now" ] && continue   # that window has turned since
      verdict "Claude's own $w limit${re:+ (resets $(when "$re"))}" "$p" || refused "$(( ${re:-$(( now + 18000 ))} + 300 ))"
      notes+=("claude $w $p %")
    done < "$lf"
  fi ;;
codex)
  f=""
  [ -d "$HOME/.codex/sessions" ] && f=$(find "$HOME/.codex/sessions" -name 'rollout-*.jsonl' -mmin -300 2>/dev/null | xargs -r ls -t 2>/dev/null | head -1)
  if [ -n "$f" ]; then
    rl=$(grep '"rate_limits"' "$f" | tail -1 | grep -o '"primary":{[^}]*}')
    cp=$(printf '%s' "$rl" | grep -o '"used_percent":[0-9.]*' | sed 's/.*://; s/\..*//')
    rs=$(printf '%s' "$rl" | grep -o '"resets_at":[0-9]*' | sed 's/.*://')
    if [ -n "$cp" ]; then
      verdict "Codex's own quota${rs:+ (resets $(when "$rs"))}" "$cp" || refused "$(( ${rs:-$(( now + 18000 ))} + 300 ))"
      notes+=("codex quota $cp %")
    fi
  fi
  [ ${#notes[@]} -gt 0 ] || notes+=("codex quota not read (no rollout in the last 5 h)") ;;
antigravity)
  q=""
  command -v agy >/dev/null 2>&1 && q=$(MSYS_NO_PATHCONV=1 timeout 60 agy -p /usage 2>/dev/null | tr -d '\r')
  case "$model" in *gemini*) grp="Gemini Models" ;; "") grp="" ;; *) grp="Claude and GPT models" ;; esac
  # each line: <group> TAB <limit> TAB <remaining>% TAB <reset ISO>; keep the group's worst limit
  worst=$(printf '%s\n' "$q" | awk -F'\t' -v grp="$grp" '
    $3 ~ /^[0-9.]+%$/ && (grp == "" || $1 == grp) { u = 100 - int($3); if (u > wu || !seen) { wu = u; w = u "\t" $4 "\t" $1 ": " $2; seen = 1 } }
    END { if (seen) print w }')
  if [ -n "$worst" ]; then
    IFS=$(printf '\t') read -r u r what <<< "$worst"
    re=$(epoch_of "$r")
    verdict "Antigravity's own quota, $what${re:+ (resets $(when "$re"))}," "$u" || refused "$(( ${re:-$(( now + 18000 ))} + 300 ))"
    notes+=("antigravity $what $u %")
  else
    notes+=("antigravity quota not readable (agy -p /usage gave nothing): not checked; a limit hit mid-work resumes as context.md says")
  fi ;;
*)
  notes+=("$prov: its quota is not readable here, not checked") ;;
esac

[ ${#notes[@]} -gt 0 ] && echo "usage check: ${notes[*]}"
bash "$here/orca.sh" "$dir" orchestration worker-start "$@"
