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
#   from 80 %    short windows need --essential; long windows print a note;
#   from 95 %    refused, whatever the flag.
# claude       limits.usage of the super's .orchestrator.json (the nearest one with "level":
#              "super", walking up from <your folder>):
#                { "window_hours": 5, "budget": <tokens read>, "worktrees": "<folder>" }
#              against the Claude tokens read in the window (scripts/tokens.sh --total, with
#              --also worktrees); and Claude's own 5-hour and weekly limits as the status line
#              last saw them (~/.claude/orchestrator-claude-limits, written by statusline.sh).
#              A budget of null or no limits.usage turns the token check off.
# quota.sh reads provider limits. Codex uses primary and secondary from its newest rollout.
# Antigravity is checked on its worst window if the quota can be read.
# An unreadable quota falls back to the current windows from the last successful read.
# A refusal waits until the latest refusing reset plus 5 minutes, with a backoff of 30 minutes
# to 4 hours when a provider window has no reset. resume.sh --provider P queues the start.
# It prints "resume-at: <ISO time, UTC>" when queued and "reset-at: <ISO time> (not queued)"
# with --no-resume or when scheduling fails.
# Starts from the same owner are taken one at a time under its launch lock.
# The start itself runs through orca.sh, which writes its debug line.
# Exit 3 = refused by the check; otherwise orca's code.
# The lock records its owner and is reclaimed when its owner dies.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: launch.sh <your folder> [--essential] [--no-resume] [--provider P] <worker-start arguments...>" >&2; exit 2; }
[ $# -ge 2 ] || usage
dir=${1//$'\r'/}; dir=${dir//\\//}; shift
dir=$(CDPATH= cd -P -- "$dir" && pwd) || exit 1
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
start=("$@")   # copy the arguments so only the queued command rewrites paths

flat() { tr -d '\r\n' < "$1"; }
ws=""; d=$dir
while :; do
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
  case "$prev" in
    --agent) agent=$a; prev=""; continue ;;
    --model) model=$a; prev=""; continue ;;
  esac
  case "$a" in
    --agent|--model) prev=$a ;;
    --agent=*) agent=${a#*=} ;;
    --model=*) model=${a#*=} ;;
  esac
done
prov=${prov:-${agent:-claude}}
case "$prov" in */*|*\\*) usage ;; esac

lock="$dir/state/.launch.lock"
resume_state="$dir/state/resume"
last_file="$resume_state/$prov.last"
backoff_file="$resume_state/$prov.backoff"
mkdir -p "$dir/state" || exit 1
bash "$here/lock.sh" take "$lock" "${ORCHESTRATOR_LOCK_TIMEOUT:-60}" --pid $$ || exit 1
trap 'bash "$here/lock.sh" drop "$lock" --pid $$' EXIT
trap 'exit 1' HUP INT TERM

verdict() { # verdict <what> <percent> <kind>: 0 go, 3 refused
  local what=$1 p=$2 kind=$3
  if [ "$p" -ge 95 ]; then
    echo "launch.sh: refused: $what at $p % (from 95 %, nothing new starts on $prov until its limit resets; write down where you are and commit)."; return 3
  elif [ "$kind" = short ] && [ "$p" -ge 80 ] && [ "$essential" = 0 ]; then
    echo "launch.sh: refused: $what at $p % (from 80 %, only a start needed to finish the open step: pass --essential; tell the user once, with tokens.sh's table)."; return 3
  fi
  return 0
}

absolute_path() {
  local path=${1//$'\r'/}
  path=${path//\\//}
  case "$path" in
    /*|[a-zA-Z]:/*) printf '%s\n' "$path" ;;
    *) printf '%s/%s\n' "${2%/}" "$path" ;;
  esac
}

absolute_start_paths() {
  local cwd i arg
  cwd=$(pwd -W 2>/dev/null || pwd) || return 1
  for ((i=0; i<${#start[@]}; i++)); do
    arg=${start[i]}
    case "$arg" in
      --) break ;;
      --spec-file)
        i=$((i + 1))
        [ -z "${start[i]:-}" ] || start[i]=$(absolute_path "${start[i]}" "$cwd") ;;
      --spec-file=?*)
        start[i]="--spec-file=$(absolute_path "${arg#*=}" "$cwd")" ;;
      --worktree)
        i=$((i + 1))
        case "${start[i]:-}" in
          path:?*) start[i]="path:$(absolute_path "${start[i]#path:}" "$cwd")" ;;
        esac ;;
      --worktree=path:?*)
        start[i]="--worktree=path:$(absolute_path "${arg#--worktree=path:}" "$cwd")" ;;
      --spec|--task-title|--task|--retry-of|--retry-request|--agent|--model|--effort|--terminal)
        i=$((i + 1)) ;;
    esac
  done
}

refused() { # refused <resume epoch>: print the resume time, queue this start for it, exit 3
  local iso out rc
  iso=$(date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ) || exit 3
  if [ "$noresume" = 1 ]; then
    echo "reset-at: $iso (not queued)"
  elif [ -n "${ORCHESTRATOR_RESUME_QUOTA:-}" ]; then
    if printf '%s\n' "$iso" > "$ORCHESTRATOR_RESUME_QUOTA"; then echo "resume-at: $iso"
    else echo "reset-at: $iso (not queued)"; fi
  else
    local again=(bash "$here/launch.sh" "$dir"); [ "$essential" = 1 ] && again+=(--essential)
    [ "$prov" = "${agent:-claude}" ] || again+=(--provider "$prov")
    if out=$(absolute_start_paths && bash "$here/resume.sh" "$dir" --provider "$prov" "$iso" "${again[@]}" "${start[@]}" 2>&1); then
      printf '%s\n' "$out"
    else
      rc=$?
      out=$(printf '%s\n' "$out" | awk '!/^resume-at: / { sub(/\r$/, ""); printf "%s%s", sep, $0; sep = " " }')
      echo "launch.sh: resume.sh failed (exit $rc)${out:+: $out}" >&2
      echo "reset-at: $iso (not queued)"
    fi
  fi
  exit 3
}

when() { date -d "@$1" +"%Y-%m-%d %H:%M" 2>/dev/null || date -r "$1" +"%Y-%m-%d %H:%M"; }
now=$(date +%s)
notes=()
refused_until=0
needs_backoff=0

wait_until() {
  if [ "$1" -gt "$refused_until" ]; then refused_until=$1; fi
}

write_state() { # write_state <file> <contents>: publish under the launch lock
  local file=$1 contents=$2 tmp
  mkdir -p "$resume_state" || return 1
  tmp=$(mktemp "$file.XXXXXX") || return 1
  if printf '%s' "$contents" > "$tmp" && mv -f "$tmp" "$file"; then return 0; fi
  rm -f "$tmp"
  return 1
}

save_limits() {
  local reading
  reading=$(awk -F '\t' -v now="$now" '
    NF >= 4 {
      kind = $3
      if (!(kind in used) || $1+0 > used[kind]+0 ||
          ($1+0 == used[kind]+0 && $2+0 > reset[kind]+0)) {
        used[kind] = $1
        reset[kind] = $2
      }
    }
    END {
      if ("short" in used) printf "%s\t%s\tshort\t%s\n", now, used["short"], reset["short"]
      if ("long" in used) printf "%s\t%s\tlong\t%s\n", now, used["long"], reset["long"]
    }' <<< "$1") || return 1
  write_state "$last_file" "${reading:+$reading$'\n'}"
}

current_limits() { # turn current cached rows back into quota.sh's format
  [ -r "$last_file" ] || return 0
  awk -F '\t' -v now="$now" -v provider="$prov" '
    { sub(/\r$/, "") }
    $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && ($4 == "-" || ($4 ~ /^[0-9]+$/ && $4+0 > now)) &&
    (($3 == "short" && now - $1 < 18000) || ($3 == "long" && now - $1 < 604800)) {
      printf "%s\t%s\t%s\tlast reading for %s %s window\n", $2, $4, $3, provider, $3
    }' "$last_file"
}

back_off() {
  local count=0 delay
  if [ -r "$backoff_file" ]; then
    count=$(tr -d '\r\n' < "$backoff_file")
    if [[ "$count" =~ ^[0-9]+$ ]]; then count=$((10#$count)); else count=0; fi
  fi
  case "$count" in
    0) delay=1800 ;;
    1) delay=3600 ;;
    2) delay=7200 ;;
    *) delay=14400 ;;
  esac
  write_state "$backoff_file" "$((count + 1))"$'\n' || echo "launch.sh: could not write $backoff_file" >&2
  wait_until "$((now + delay))"
}

# check_limits <quota.sh lines>: collect every refusal before deciding when to retry
check_limits() {
  local used reset kind what reset_note
  while IFS=$'\t' read -r used reset kind what; do
    [ -n "$used" ] || continue
    reset_note=""
    [ "$reset" = - ] || reset_note=" (resets $(when "$reset"))"
    if verdict "$what$reset_note" "$used" "$kind"; then
      notes+=("$what $used %")
    elif [ "$reset" = - ]; then
      needs_backoff=1
    else
      wait_until "$((reset + 300))"
    fi
  done <<< "$1"
}

if [ "$prov" = claude ] && [ -n "$budget" ] && [ "$budget" -gt 0 ]; then
  args=("$ws" --hours "$hours" --total); [ -n "$wt" ] && args+=(--also "$wt")
  used=$(bash "$here/tokens.sh" "${args[@]}" 2>/dev/null); used=${used:-0}
  p=$(( used * 100 / budget ))
  if verdict "Claude tokens read in the window ($hours h), $used of $budget," "$p" short; then
    notes+=("budget $p %")
  else
    o=$(bash "$here/tokens.sh" "${args[@]/--total/--oldest}" 2>/dev/null)
    if [ -n "$o" ] && oldest=$(date -u -d "${o/T/ } UTC" +%s 2>/dev/null || date -j -u -f '%Y-%m-%dT%H:%M:%S' "$o" +%s); then
      wait_until "$((oldest + hours * 3600 + 300))"
    else
      wait_until "$((now + hours * 3600))"
    fi
  fi
fi

quota_args=("$prov"); [ -n "$model" ] && quota_args+=(--model "$model")
quota_error=$(mktemp) || exit 1
if limits=$(bash "$here/quota.sh" "${quota_args[@]}" 2>"$quota_error"); then
  limits=${limits//$'\r'/}
  save_limits "$limits" || echo "launch.sh: could not write $last_file" >&2
else
  limits=$(current_limits)
  # Claude without a status-line file or a saved reading relies on the token budget.
  if [ -z "$limits" ] && { [ "$prov" != claude ] || [ -f "$HOME/.claude/orchestrator-claude-limits" ] || [ -f "$last_file" ]; }; then
    reason=$(tr -d '\r' < "$quota_error" | sed -n '1s/^quota\.sh: //; 1p')
    notes+=("quota not read: ${reason:-$prov quota unavailable}")
  fi
fi
rm -f "$quota_error"

# Antigravity is checked on the worst line, using that line's kind.
[ "$prov" != antigravity ] || limits=$(printf '%s\n' "$limits" | sort -t$'\t' -k1,1nr | head -1)
check_limits "$limits"

[ ${#notes[@]} -gt 0 ] && echo "usage check: ${notes[*]}"
[ "$needs_backoff" = 0 ] || back_off
[ "$refused_until" = 0 ] || refused "$refused_until"
rm -f "$backoff_file"

# Record every start (continuation.sh scan finds a worker stopped on a usage limit by it):
# state/launches/<dispatch>.argv, "key TAB value" per line, written atomically. A failed write
# is reported and never changes the exit code; the start is never retried.
absolute_path() {
  local path=${1//$'\r'/}
  path=${path//\\//}
  case "$path" in
    /*)
      if command -v cygpath >/dev/null 2>&1; then cygpath -am -- "$path"
      else printf '%s\n' "$path"; fi ;;
    [a-zA-Z]:/*) printf '%s\n' "$path" ;;
    *) printf '%s/%s\n' "${2%/}" "$path" ;;
  esac
}

# Same logic as save_argv in continuation.sh (copied, not sourced).
save_argv() {
  local cwd i arg saved
  local -a words=("$@")
  cwd=$(pwd -W 2>/dev/null || pwd) || return 1
  for ((i=0; i<${#words[@]}; i++)); do
    arg=${words[i]}
    case "$arg" in
      --) break ;;
      --spec-file)
        i=$((i + 1))
        [ -z "${words[i]:-}" ] || words[i]=$(absolute_path "${words[i]}" "$cwd") || return 1 ;;
      --spec-file=?*)
        words[i]="--spec-file=$(absolute_path "${arg#*=}" "$cwd")" || return 1 ;;
      --worktree)
        i=$((i + 1))
        case "${words[i]:-}" in
          path:?*) words[i]="path:$(absolute_path "${words[i]#path:}" "$cwd")" || return 1 ;;
        esac ;;
      --worktree=path:?*)
        words[i]="--worktree=path:$(absolute_path "${arg#--worktree=path:}" "$cwd")" || return 1 ;;
      --spec|--task-title|--task|--retry-of|--retry-request|--agent|--model|--effort|--terminal)
        i=$((i + 1)) ;;
    esac
  done
  printf -v saved '%q ' "${words[@]}"
  printf '%s\n' "${saved% }"
}

# record_launch <orca.sh stdout> <worker-start words...>
record_launch() {
  local out=$1 id term agent="" model="" name="" i arg saved tmp folder
  shift
  id=$(printf '%s' "$out" | sed -n 's/.*dispatchId"\{0,1\}[[:space:]]*[=:][[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  [ -n "$id" ] || return 0
  [[ "$id" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "launch.sh: could not record the launch of $id" >&2; return 0; }
  term=$(printf ' %s' "$out" | sed -n 's/.*[^A-Za-z]terminal"\{0,1\}[[:space:]]*[=:][[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  local -a w=("$@")
  for ((i=0; i<${#w[@]}; i++)); do
    arg=${w[i]}
    case "$arg" in
      --) break ;;
      --agent) agent=${w[i+1]:-}; i=$((i + 1)) ;;
      --agent=*) agent=${arg#*=} ;;
      --model) model=${w[i+1]:-}; i=$((i + 1)) ;;
      --model=*) model=${arg#*=} ;;
      --name) name=${w[i+1]:-}; i=$((i + 1)) ;;
      --name=*) name=${arg#*=} ;;
    esac
  done
  [ -n "$agent" ] || agent=$prov
  folder="$dir/state/launches"
  if saved=$(save_argv "$@") && mkdir -p "$folder" && tmp=$(mktemp "$folder/.$id.XXXXXX") &&
     {
       printf 'argv\t%s\n' "$saved"
       printf 'dispatch\t%s\n' "$id"
       printf 'terminal\t%s\n' "$term"
       printf 'agent\t%s\n' "$agent"
       printf 'model\t%s\n' "$(printf '%s' "$model" | tr '\t\r\n' '   ')"
       printf 'name\t%s\n' "$(printf '%s' "$name" | tr '\t\r\n' '   ')"
       printf 'started\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
     } > "$tmp" && mv -f "$tmp" "$folder/$id.argv"; then
    :
  else
    [ -z "${tmp:-}" ] || rm -f "$tmp"
    echo "launch.sh: could not record the launch of $id" >&2
  fi
  return 0
}

out=$(bash "$here/orca.sh" "$dir" orchestration worker-start "$@"); rc=$?
printf '%s\n' "$out"
record_launch "$out" "$@"
exit "$rc"
