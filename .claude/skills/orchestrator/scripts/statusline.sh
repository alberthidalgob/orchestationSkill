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
# Set ORCHESTRATOR_STATUSLINE_READ_ONLY=1 to skip the cache, rate-limit writes and Orca hook.
# Always exits 0 and prints at most one line.

read_only=${ORCHESTRATOR_STATUSLINE_READ_ONLY:-0}
input=""
if [ ! -t 0 ]; then
  if [ "$#" -eq 0 ]; then
    input=$(cat 2>/dev/null || true)
  else
    # A bot hook passes a folder and JSON. A manual call can leave a pipe open.
    IFS= read -r -d '' -t 2 input 2>/dev/null || true
  fi
fi

flat_input=${input//$'\r'/}
flat_input=${flat_input//$'\n'/}
field() { # value of a "key":"value" pair in the JSON input
  printf '%s\n' "$flat_input" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"
}
unescape() { sed 's#\\\\#/#g; s#\\#/#g; s#//*#/#g'; }

dir=${1:-$(field current_dir | unescape)}
[ -n "$dir" ] || dir=$(field cwd | unescape)
[ -n "$dir" ] || dir=$(pwd)
original_dir=$PWD
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)

# This statusLine replaces Orca's own (claude-statusline.cmd in the user's settings), which
# forwards the rate limits to Orca and prints nothing. Pass it the same input, so both work.
orca_sl="${USERPROFILE:-$HOME}/.orca/agent-hooks/claude-statusline.cmd"
forward=0
if [ "$read_only" != 1 ] && [ -n "$input" ] && [ -n "${ORCA_PANE_KEY:-}" ] && [ -f "$orca_sl" ] && command -v cmd.exe >/dev/null 2>&1; then
  if command -v timeout >/dev/null 2>&1; then timer=timeout; forward=1
  elif command -v gtimeout >/dev/null 2>&1; then timer=gtimeout; forward=1; fi
fi

cache_key() {
  local path stamps
  # Invalidate the rendered line when the status line script changes on upgrade.
  local files=("$here/statusline.sh" .orchestrator.json state/focus.md state/tasks.md reports/pile-log.md subs/*/reports/outbox.md)
  local present=()
  # A sub reads its focus from the super (pile.sh focus), so the super's file also invalidates the cache.
  grep -q '"level"[[:space:]]*:[[:space:]]*"sub"' .orchestrator.json 2>/dev/null && files+=(../../state/focus.md)
  [ -z "$transcript" ] || files+=("$transcript")
  for path in "${files[@]}"; do
    [ ! -f "$path" ] || present+=("$path")
  done
  # Include paths so adding, removing or replacing a pile outbox invalidates the cache.
  stamps=$(stat -L -c '%y %s %n' -- "${present[@]}" 2>/dev/null ||
    stat -L -f '%m %z %N' -- "${present[@]}" 2>/dev/null) || return 1
  # The input contains rate_limits. Scope forwarding to the pane and local limits to HOME.
  # The working directory is not part of the key: the line depends only on the resolved folder.
  local keyed
  keyed=$(printf '%s' "$flat_input" | sed -e 's/"cwd"[[:space:]]*:[[:space:]]*"[^"]*"/"cwd":""/g' \
    -e 's/"current_dir"[[:space:]]*:[[:space:]]*"[^"]*"/"current_dir":""/g')
  printf '%s\0' "$keyed" "$PWD" "$stamps" "${ORCA_PANE_KEY:-}" "$forward" "$HOME" "${CLAUDE_CONFIG_DIR:-}" | cksum
}

read_cache() {
  local stored_key extra
  IFS= read -r stored_key && [ "$stored_key" = "$key" ] &&
    IFS= read -r cached_line && [ -n "$cached_line" ] &&
    ! IFS= read -r extra && [ -z "$extra" ]
}

workspace=0
cache=state/.statusline.cache
key=""
# The cache and the files belong to the orchestrator folder pile.sh resolves (the nearest
# .orchestrator.json at or above the directory), so a subfolder shares its folder's cache.
root=$(bash "$here/pile.sh" root "$dir" 2>/dev/null) || root=""
if [ -n "$root" ] && CDPATH= cd -- "$root" 2>/dev/null; then
  workspace=1
  transcript=$(field transcript_path | unescape)
  if [ "$read_only" != 1 ]; then key=$(cache_key) || key=""; fi
  if [ -n "$key" ] && [ -f "$cache" ] && read_cache 2>/dev/null < "$cache"; then
    printf '%s\n' "$cached_line"
    exit 0
  fi
fi

if [ "$forward" = 1 ]; then
  (
    cd "$original_dir" || exit
    hook=$(cygpath -w "$orca_sl" 2>/dev/null || printf '%s' "$orca_sl")
    printf '%s' "$input" | "$timer" -k 1s 2s cmd.exe //c "$hook"
  ) </dev/null >/dev/null 2>&1 &
fi

# Claude's real usage limits, account-wide, for launch.sh: one line per window,
# "<window> <used %> <resets_at>", in ${CLAUDE_CONFIG_DIR:-~/.claude}/orchestrator-claude-limits.
if [ "$read_only" != 1 ] && [[ "$flat_input" == *'"rate_limits"'* ]]; then
  flatin=${flat_input// /}
  rl=""
  for w in five_hour seven_day; do
    b=$(printf '%s' "$flatin" | grep -o "\"$w\":{[^}]*}" | head -1)
    p=$(printf '%s' "$b" | grep -o '"used_percentage":[0-9.]*' | sed 's/.*://; s/\..*//')
    r=$(printf '%s' "$b" | grep -o '"resets_at":"*[^,}"]*' | sed 's/^"resets_at":"*//')
    [ -n "$p" ] && rl="$rl$w $p ${r:--}"$'\n'
  done
  if [ -n "$rl" ]; then
    { printf '%s' "$rl" > "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/orchestrator-claude-limits"; } 2>/dev/null || key=""
  fi
fi

[ "$workspace" = 1 ] || exit 0

cfg=$(tr -d '\r' < .orchestrator.json)
jget() { printf '%s' "$cfg" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1; }
level=$(jget level); name=$(jget name)

# Colors (ANSI), one per item: role (blue super, orange sub), focus green,
# pile cyan (yellow when a sub is waiting), out of focus grey, tasks blue, context grey
# that turns yellow past limits.context.reset and red past limits.context.hard.
R=$'\033[0m'; DIM=$'\033[2m'; B=$'\033[1m'
RED=$'\033[38;5;203m'; ORANGE=$'\033[38;5;208m'; GREEN=$'\033[38;5;77m'; CYAN=$'\033[38;5;80m'
YELLOW=$'\033[38;5;221m'; BLUE=$'\033[38;5;111m'; GREY=$'\033[38;5;245m'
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

if [ "$level" = sub ]; then
  focus=$(bash "$here/pile.sh" focus . 2>/dev/null)   # from the super's state/focus.md (pile.md)
else
  focus=$(cat state/focus.md 2>/dev/null | tr -d '\r')
fi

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
  [ -n "$off" ] && off="${SEP}${GREY}off: ${off}${R}"

  line="${BLUE}${B}super${R}${SEP}${f}${SEP}${p}${off}${ctx}"
else
  if [ "$focus" = unparsed ]; then f="${YELLOW}? focus.md unparsed · pile${R}"   # the super's file is not in its format
  elif printf '%s\n' "$focus" | grep -qi 'out of focus'; then f="${GREY}○ out of focus · pile${R}"
  elif printf '%s\n' "$focus" | grep -qi 'in focus'; then f="${GREEN}● in focus${R}"
  elif [ "$focus" = setup ]; then f="${GREY}⚙ setup · pile${R}"
  else f="${GREEN}○ no focus set${R}"; fi
  open=$(cat state/tasks.md 2>/dev/null | tr -d '\r' | grep -c '^| [0-9]\{4\}-' || true)
  line="${ORANGE}${B}sub ${name}${R}${SEP}${f}${SEP}${BLUE}tasks: ${open:-0}${R}${ctx}"
fi

if [ -n "$key" ] && [ ! -d "$cache" ] && tmp=$(mktemp "$cache.XXXXXX" 2>/dev/null); then
  if ! { printf '%s\n' "$key" "$line" > "$tmp" && mv -f -- "$tmp" "$cache"; } 2>/dev/null; then
    rm -f -- "$tmp" 2>/dev/null
  fi
fi
printf '%s\n' "$line"
exit 0
