#!/usr/bin/env bash
# statusline.sh: Claude Code's status line for an orchestrator (references/pile.md, "Status line").
#
# Set as "statusLine" in each orchestrator folder's .claude/settings.json
# (templates/claude-settings.json). Claude Code runs it and draws what it prints
# under the prompt, in color. It never enters the model's context: no tokens.
#
#   super: role · focus task (projects) · pile counts · out of focus · context
#   sub:   role · in or out of focus · open tasks · context
#
# Can also be run by hand: statusline.sh [<orchestrator folder>]
# Only bash, grep, sed, awk, tr. Always exits 0 and prints at most one line.

input=""
[ -t 0 ] || input=$(cat 2>/dev/null || true)

# This statusLine replaces Orca's own (claude-statusline.cmd in the user's settings), which
# forwards the rate limits to Orca and prints nothing. Pass it the same input, so both work.
orca_sl="${USERPROFILE:-$HOME}/.orca/agent-hooks/claude-statusline.cmd"
if [ -n "$input" ] && [ -n "${ORCA_PANE_KEY:-}" ] && [ -f "$orca_sl" ] && command -v cmd.exe >/dev/null 2>&1; then
  ( printf '%s' "$input" | cmd.exe //c "$(cygpath -w "$orca_sl" 2>/dev/null || printf '%s' "$orca_sl")" >/dev/null 2>&1 & )
fi

# Claude's real usage limits, account-wide, for launch.sh: one line per window,
# "<window> <used %> <resets_at>", in ~/.claude/orchestrator-claude-limits.
if printf '%s' "$input" | grep -q '"rate_limits"'; then
  flatin=$(printf '%s' "$input" | tr -d '\r\n ')
  rl=""
  for w in five_hour seven_day; do
    b=$(printf '%s' "$flatin" | grep -o "\"$w\":{[^}]*}" | head -1)
    p=$(printf '%s' "$b" | grep -o '"used_percentage":[0-9.]*' | sed 's/.*://; s/\..*//')
    r=$(printf '%s' "$b" | grep -o '"resets_at":"*[^,}"]*' | sed 's/^"resets_at":"*//')
    [ -n "$p" ] && rl="$rl$w $p ${r:--}"$'\n'
  done
  [ -n "$rl" ] && { printf "%s" "$rl" > "$HOME/.claude/orchestrator-claude-limits"; } 2>/dev/null
fi

field() { # value of a "key":"value" pair in the JSON input
  printf '%s' "$input" | tr -d '\n' | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1
}
unescape() { sed 's#\\\\#/#g; s#\\#/#g; s#//*#/#g'; }

dir=${1:-$(field current_dir | unescape)}
[ -n "$dir" ] || dir=$(field cwd | unescape)
[ -n "$dir" ] || dir=$(pwd)
transcript=$(field transcript_path | unescape)
here=$(cd "$(dirname "$0")" && pwd)

cd "$dir" 2>/dev/null || exit 0
[ -f .orchestrator.json ] || exit 0

cfg=$(tr -d '\r' < .orchestrator.json)
jget() { printf '%s' "$cfg" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1; }
level=$(jget level); name=$(jget name)

# Colors (ANSI), one per item: role (red super, orange sub, as their Orca badges), focus green,
# pile cyan (yellow when a sub is waiting), out of focus magenta, tasks blue, context grey
# that turns yellow past limits.context.reset and red past limits.context.hard.
R=$'\033[0m'; DIM=$'\033[2m'; B=$'\033[1m'
RED=$'\033[38;5;203m'; ORANGE=$'\033[38;5;208m'; GREEN=$'\033[38;5;77m'; CYAN=$'\033[38;5;80m'
YELLOW=$'\033[38;5;221m'; MAGENTA=$'\033[38;5;176m'; BLUE=$'\033[38;5;111m'; GREY=$'\033[38;5;245m'
SEP=" ${DIM}│${R} "

short() { sed 's/^[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-//'; }   # task ID without its date
clip() { awk -v n="$1" '{ if (length($0) > n) print substr($0, 1, n - 1) "…"; else print }'; }

# Context of this session: the last call's input, from the transcript.
ctx=""
if [ -n "$transcript" ] && [ -f "$transcript" ]; then
  u=$(tail -n 200 "$transcript" | grep -o '"usage":{[^}]*}' | tail -1)
  if [ -n "$u" ]; then
    total=0
    for k in input_tokens cache_creation_input_tokens cache_read_input_tokens; do
      v=$(printf '%s' "$u" | sed -n "s/.*\"$k\":\([0-9]*\).*/\1/p"); total=$((total + ${v:-0}))
    done
    k=$((total / 1000))
    # Thresholds from limits.context (references/context.md), defaults 120k and 160k.
    lim() { printf '%s' "$cfg" | tr -d '\n' | sed -n "s/.*\"context\"[[:space:]]*:[[:space:]]*{[^}]*\"$1\"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p"; }
    reset=$(lim reset); hard=$(lim hard); reset=${reset:-120000}; hard=${hard:-160000}
    if [ "$total" -ge "$hard" ]; then c=$RED; elif [ "$total" -ge "$reset" ]; then c=$YELLOW; else c=$GREY; fi
    ctx="${SEP}${c}ctx ${k}k${R}"
  fi
fi

focus=$(cat state/focus.md 2>/dev/null | tr -d '\r')

if [ "$level" = super ]; then
  task=$(printf '%s\n' "$focus" | sed -n 's/^- Task:[[:space:]]*\([^ ·]*\).*/\1/p' | head -1 | short)
  projects=$(printf '%s\n' "$focus" | sed -n 's/^- Task:.*projects:[[:space:]]*\([^·]*\).*/\1/p' | head -1 | sed 's/[[:space:]]*$//')
  [ -z "$task" ] && task=$(printf '%s\n' "$focus" | sed -n 's/^- Project:[[:space:]]*\([^ ·]*\).*/\1 (no task)/p' | head -1)
  if printf '%s\n' "$focus" | grep -q '^- Setup:'; then f="${GREEN}⚙ setup${R}"   # pile.md, "Setup"
  elif [ -n "$task" ]; then f="${GREEN}● ${task}${R}"; [ -n "$projects" ] && f="$f ${DIM}(${projects})${R}"
  else f="${GREEN}○ no focus${R}"; fi

  pile=$(bash "$here/pile.sh" count . 2>/dev/null | head -1)
  case "$pile" in
    ''|*empty*) p="${CYAN}pile empty${R}" ;;
    *waiting*) p="${YELLOW}${pile}${R}" ;;
    *) p="${CYAN}${B}${pile}${R}" ;;
  esac

  off=$(printf '%s\n' "$focus" | sed -n 's/^- Out of focus[^:]*:[[:space:]]*//p' | head -1 | sed 's/ (.*//' | clip 50)
  [ -n "$off" ] && off="${SEP}${MAGENTA}off: ${off}${R}"

  printf '%s\n' "${RED}${B}super${R}${SEP}${f}${SEP}${p}${off}${ctx}"
else
  if printf '%s\n' "$focus" | grep -qi 'out of focus'; then f="${MAGENTA}○ out of focus · pile${R}"
  elif printf '%s\n' "$focus" | grep -qi 'in focus'; then f="${GREEN}● in focus${R}"
  else f="${GREEN}○ no focus set${R}"; fi
  open=$(cat state/tasks.md 2>/dev/null | tr -d '\r' | grep -c '^| [0-9]\{4\}-' || true)
  printf '%s\n' "${ORANGE}${B}sub ${name}${R}${SEP}${f}${SEP}${BLUE}tasks: ${open:-0}${R}${ctx}"
fi
exit 0
