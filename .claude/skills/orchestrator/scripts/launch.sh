#!/usr/bin/env bash
# launch.sh: start a sub or a worker only within the usage check (references/usage-limits.md,
# "When the usage limit stops everything").
#
#   launch.sh <your folder> [--essential] [--no-resume] [--provider P] <worker-start arguments...>
#   launch.sh <your folder> --independent [--replace-dead] [--essential] [--no-resume] [--provider P]
#     --agent A --worktree W (--spec-file F | --prompt TEXT) [--model M] [--effort E]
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
#              last saw them (${CLAUDE_CONFIG_DIR:-~/.claude}/orchestrator-claude-limits, written by statusline.sh).
#              A budget of null or no limits.usage turns the token check off.
# quota.sh reads provider limits. Codex uses primary and secondary from its newest rollout.
# Antigravity is checked on its worst window if the quota can be read.
# An unreadable quota falls back to the current windows from the last successful read.
# state/resume/P.last stores one row per kind, with the reading epoch, percent used, kind
# (short or long) and reset epoch (or -), separated by tabs. The short and long rows are
# valid for 5 hours and 7 days respectively, and only before a known reset.
# A refusal waits until the latest refusing reset plus 5 minutes, with a backoff of 30 minutes
# to 4 hours when a provider window has no reset. resume.sh --provider P queues the start.
# A token-budget refusal uses the oldest Claude call in the window, plus window_hours and
# 5 minutes. Without that oldest call it uses window_hours from now. state/resume/P.backoff
# counts retries at 30, 60 and 120 minutes, then 4 hours. A permitted start clears the count.
# It prints "resume-at: <ISO time, UTC>" when queued and "reset-at: <ISO time> (not queued)"
# with --no-resume or when scheduling fails.
# A spec piped on stdin (--spec-file -) is saved first to state/launches/specs/<stamp>-<pid>.md
# under the owner's folder, and the start, the queued line and state/launches/*.argv all name
# that file. It is kept as long as the argv record or the queued line that names it exists:
# nothing in these scripts deletes it, so removing an old record or a done queue entry must remove
# its spec too (otherwise it stays, one small file per piped start).
# Starts from the same owner are taken one at a time under its launch lock.
# The start itself runs through orca.sh, which writes its debug line.
# A pre-start unknown-model rejection gets one retry with the agent's default model.
# A confirmed dispatch writes state/launches/<dispatch>.argv for continuation.sh scan.
# Its tab-separated keys and values hold argv, dispatch, terminal, agent, model, name and
# started. The saved argv uses absolute spec and worktree paths and reflects any default-model
# retry. An independent start has no dispatch record. A write failure leaves the start's exit
# code alone.
# Exit 3 = refused by the check; 2 = a usage error or a folder that does not exist; otherwise
# orca's code.
# The lock records its owner and is reclaimed when its owner dies.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: launch.sh <your folder> [--independent [--replace-dead]] [--essential] [--no-resume] [--provider P] <start arguments...> (see the header)" >&2; exit 2; }
[ $# -ge 2 ] || usage
dir=${1//$'\r'/}; dir=${dir//\\//}; shift
# "." or a relative folder resolves against the current directory.
resolved=$(CDPATH= cd -P -- "$dir" 2>/dev/null && pwd) || { echo "launch.sh: no such folder: $dir" >&2; exit 2; }
dir=$resolved
essential=0; noresume=0; independent=0; replace_dead=0; prov=""
while :; do
  case "$1" in
    --essential) essential=1; shift ;;
    --no-resume) noresume=1; shift ;;
    --independent) independent=1; shift ;;
    --replace-dead) replace_dead=1; shift ;;
    --provider) [ $# -ge 2 ] || usage; prov=$2; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || usage
[ "$replace_dead" = 0 ] || [ "$independent" = 1 ] || usage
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

# A spec read from stdin ("--spec-file -") is saved once, before anything queues or records the
# line, to state/launches/specs/<stamp>-<pid>.md (written atomically, under this owner's state/).
# From here on every word, the immediate start, the queued line and the argv record, names that
# file, so a replay later delivers the same text. A file literally named "-" is never the spec.
save_stdin_spec() {
  local i arg folder tmp final shown
  for ((i=0; i<${#start[@]}; i++)); do
    arg=${start[i]}
    case "$arg" in
      --) return 0 ;;
      --spec-file|--spec-file=-)
        if [ "$arg" = --spec-file ]; then [ "${start[i+1]:-}" = - ] || { i=$((i + 1)); continue; }
        fi
        folder="$dir/state/launches/specs"
        mkdir -p "$folder" || exit 1
        tmp=$(mktemp "$folder/.spec.XXXXXX") || exit 1
        cat > "$tmp" || { rm -f "$tmp"; exit 1; }
        final="$folder/$(date +%Y%m%dT%H%M%S)-$$.md"
        mv -f "$tmp" "$final" || { rm -f "$tmp"; exit 1; }
        shown=$(cygpath -m "$final" 2>/dev/null) || shown=$final
        if [ "$arg" = --spec-file ]; then start[i+1]=$shown; else start[i]="--spec-file=$shown"; fi
        return 0 ;;
      --agent|--worktree|--prompt|--model|--effort|--environment|--spec|--task|--on|--terminal|--task-title|--deps|\
      --parent|--name|--repo|--base-branch|--display-name|--comment|--setup|--retry-of|--timeout-ms|--run|\
      --from|--retry-request|--item|--for|--pairing-code)
        i=$((i + 1)) ;;
    esac
  done
}

parse_independent() {
  local flag value effort="" content="" environment=""
  while [ $# -gt 0 ]; do
    flag=$1
    shift
    case "${flag%%=*}" in
      --agent|--worktree|--spec-file|--prompt|--model|--effort|--environment) ;;
      *)
        echo "launch.sh: ${flag%%=*} is not supported with --independent" >&2
        exit 2 ;;
    esac
    if [[ "$flag" == *=* ]]; then
      value=${flag#*=}; flag=${flag%%=*}
    else
      [ $# -gt 0 ] || usage
      value=$1
      shift
    fi
    case "$flag" in
      --agent) agent=$value ;;
      --worktree) worktree=$value ;;
      --model) model=$value ;;
      --effort) effort=$value ;;
      --environment)
        [ "$value" = local ] || { echo "launch.sh: --independent runs on this machine only (--environment local)" >&2; exit 2; }
        environment=$value ;;
      --prompt|--spec-file)
        [ -z "$content" ] || usage
        content=$flag
        if [ "$flag" = --spec-file ]; then spec_file=$value
        else prompt=$value; fi ;;
    esac
  done
  [ -n "$agent" ] && [ -n "$worktree" ] && [ -n "$content" ] || usage
  [ -z "$effort" ] || [ -n "$model" ] || usage
  if [ "$content" = --spec-file ]; then
    spec_file=${spec_file//$'\r'/}; spec_file=${spec_file//\\//}
    # A sentinel keeps any trailing newlines when reading the prompt.
    prompt=$(tr -d '\r' < "$spec_file" && printf '.') || exit 1
    prompt=${prompt%.}
  fi
  launch_args=(--agent "$agent" --worktree "$worktree" --prompt "$prompt")
  [ -z "$environment" ] || launch_args+=(--environment "$environment")
  default_start=("${launch_args[@]}" --surface terminal --json)
  [ -z "$model" ] || launch_args+=(--model "$model")
  [ -z "$effort" ] || launch_args+=(--effort "$effort")
  launch_args+=(--surface terminal --json)
}

parse_worker() {
  local i arg
  local -a words terminal_start=()
  local kept_terminal=0
  for ((i=0; i<${#start[@]}; i++)); do
    arg=${start[i]}
    case "$arg" in
      --)
        default_start+=("${start[@]:i}")
        terminal_start+=("${start[@]:i}")
        break ;;
      --model) model=${start[i+1]:-}; i=$((i + 1)); continue ;;
      --model=*) model=${arg#*=}; continue ;;
      --effort) i=$((i + 1)); continue ;;
      --effort=*) continue ;;
    esac
    words=("$arg")
    case "$arg" in
      --agent) agent=${start[i+1]:-} ;;
      --agent=*) agent=${arg#*=} ;;
      --worktree) worktree=${start[i+1]:-} ;;
      --worktree=*) worktree=${arg#*=} ;;
      --on|--on=*|--pairing-code|--pairing-code=*) remote_worker=1 ;;
      --environment) [ "${start[i+1]:-}" = local ] || remote_worker=1 ;;
      --environment=*) [ "${arg#*=}" = local ] || remote_worker=1 ;;
      --name) name=${start[i+1]:-} ;;
      --name=*) name=${arg#*=} ;;
      --terminal|--terminal=*) kept_terminal=1 ;;
      --spec-file) [ "${start[i+1]:-}" != - ] || spec_stdin=1 ;;
      --spec-file=-) spec_stdin=1 ;;
    esac
    case "$arg" in
      --spec-file|--spec|--task|--on|--worktree|--agent|--terminal|--task-title|--deps|--parent|\
      --name|--repo|--base-branch|--display-name|--comment|--setup|--retry-of|--timeout-ms|--run|\
      --from|--retry-request|--item|--for|--environment|--pairing-code|--surface)
        i=$((i + 1)); [ "$i" -ge "${#start[@]}" ] || words+=("${start[i]}") ;;
    esac
    default_start+=("${words[@]}")
    case "${arg%%=*}" in
      --agent|--worktree|--name|--repo|--base-branch|--display-name|--comment|--setup|--surface) ;;
      *) terminal_start+=("${words[@]}") ;;
    esac
  done
  if [ "$kept_terminal" = 1 ]; then
    # The handle already selects the agent, model, and workspace for this dispatch.
    start=("${terminal_start[@]}")
    model=
    name=
  fi
}

agent=""; model=""; name=""; worktree=""; remote_worker=0; spec_stdin=0; default_start=()
save_stdin_spec
set -- "${start[@]}"
launch_command=(orchestration worker-start)
if [ "$independent" = 1 ]; then
  parse_independent "$@"
  launch_command=(agent launch)
  set -- "${launch_args[@]}"
else
  parse_worker
  set -- "${start[@]}"
fi
prov=${prov:-${agent:-claude}}
case "$prov" in */*|*\\*) usage ;; esac

lock="$dir/state/.launch.lock"
resume_state="$dir/state/resume"
last_file="$resume_state/$prov.last"
backoff_file="$resume_state/$prov.backoff"
mkdir -p "$dir/state" || exit 1
bash "$here/lock.sh" take "$lock" "${ORCHESTRATOR_LOCK_TIMEOUT:-60}" --pid $$ || exit 1
trap 'if [ -n "${retry_tmp:-}" ]; then rm -f -- "$retry_tmp/spec" "$retry_tmp/stderr"; rmdir -- "$retry_tmp"; fi
      bash "$here/lock.sh" drop "$lock" --pid $$' EXIT
trap 'exit 1' HUP INT TERM

check_independent_folder() {
  local kind answer fields status
  for kind in agent terminal; do
    status=0
    if answer=$(bash "$here/orca.sh" "$dir" --whole "$kind" list --environment local --worktree "$worktree") &&
        fields=$(printf '%s\n' "$answer" | awk -f "$here/json-fields.awk"); then
      awk -F '\t' -v kind="$kind" -v list="/result/${kind}s" '
        $1 == "/ok" && $2 == "literal" && $3 == "true" { ok = 1 }
        $1 == list && $2 == "[" { array = 1 }
        index($1, list "/") == 1 {
          depth = split($1, path, "/")
          seen[path[4]] = 1
          if (depth == 5 && path[5] == "state" && $2 == "string") state[path[4]] = $3
        }
        $1 == "/result/truncated" && $3 == "true" { truncated = 1 }
        END {
          if (!ok || !array) exit 2
          for (i in seen) {
            if (kind != "terminal" || state[i] != "exited") exit 1
          }
          if (truncated) exit 2
        }' <<< "$fields" || status=$?
    else
      status=2
    fi
    case "$status" in
      0) ;;
      1)
        printf 'launch.sh: refusing a second independent sub in %s: Orca still lists an existing %s session. Use --replace-dead only after checking that the old session cannot resume.\n' "$worktree" "$kind" >&2
        return 1 ;;
      *)
        printf 'launch.sh: could not verify the Orca %s inventory for %s.\n' "$kind" "$worktree" >&2
        return 1 ;;
    esac
  done
}

if [ "$independent" = 1 ] && [ "$replace_dead" = 0 ]; then
  check_independent_folder || exit 1
fi

verdict() { # verdict <what> <percent> <kind>: 0 go, 3 refused
  local what=$1 p=$2 kind=$3
  if [ "$p" -ge 95 ]; then
    echo "launch.sh: refused: $what at $p % (from 95 %, nothing new starts on $prov until its limit resets; write down where you are and commit)."; return 3
  elif [ "$kind" = short ] && [ "$p" -ge 80 ] && [ "$essential" = 0 ]; then
    echo "launch.sh: refused: $what at $p % (from 80 %, only a start needed to finish the open step: pass --essential; tell the user once, with tokens.sh's table)."; return 3
  fi
  return 0
}

# absolute_path <path> <cwd>: <path> made absolute in C:/... form (the same as continuation.sh's).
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
      --prompt|--spec|--task-title|--task|--retry-of|--retry-request|--agent|--model|--effort|--terminal)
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
    [ "$independent" = 0 ] || again+=(--independent)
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
  if [ -z "$limits" ] && { [ "$prov" != claude ] || [ -f "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/orchestrator-claude-limits" ] || [ -f "$last_file" ]; }; then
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
# is reported and never changes the exit code or triggers a retry.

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
  local out=$1 id term saved tmp folder
  shift
  id=$(printf '%s' "$out" | sed -n 's/.*dispatchId"\{0,1\}[[:space:]]*[=:][[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  [ -n "$id" ] || return 0
  [[ "$id" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo "launch.sh: could not record the launch of $id" >&2; return 0; }
  term=$(printf ' %s' "$out" | sed -n 's/.*[^A-Za-z]terminal"\{0,1\}[[:space:]]*[=:][[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
  folder="$dir/state/launches"
  if saved=$(save_argv "$@") && mkdir -p "$folder" && tmp=$(mktemp "$folder/.$id.XXXXXX") &&
     {
       printf 'argv\t%s\n' "$saved"
       printf 'dispatch\t%s\n' "$id"
       printf 'terminal\t%s\n' "$term"
       printf 'agent\t%s\n' "${agent:-$prov}"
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

# drop_queued_start <worker-start words...>: a start Orca accepted leaves every provider's
# resume queue (it may have been queued under another agent), so the replay never starts the
# same task again.
drop_queued_start() {
  local title= id= task arg i p queued=0
  local -a words=("$@") by=()
  for p in claude codex antigravity; do
    [ ! -s "$resume_state/$p.queue" ] || queued=1
  done
  [ "$queued" = 1 ] || return 0
  for ((i=0; i<${#words[@]}; i++)); do
    arg=${words[i]}
    case "$arg" in
      --) break ;;
      --task-title) i=$((i + 1)); title=${words[i]:-} ;;
      --task-title=*) title=${arg#*=} ;;
      --task) i=$((i + 1)); id=${words[i]:-} ;;
      --task=*) id=${arg#*=} ;;
      --spec-file|--spec|--prompt|--on|--worktree|--agent|--terminal|--deps|--parent|--name|--repo|\
      --base-branch|--display-name|--comment|--setup|--retry-of|--timeout-ms|--run|--from|\
      --retry-request|--item|--for|--environment|--pairing-code|--model|--effort)
        i=$((i + 1)) ;;
    esac
  done
  [ -z "$title" ] || by+=(--task-title "$title")
  [ -z "$id" ] || by+=(--task "$id")
  [ "${#by[@]}" -gt 0 ] || return 0
  task=${title:-$id}
  if bash "$here/resume.sh" "$dir" --drop "${by[@]}" | grep -q '^dropped: '; then
    printf 'resume: dropped queued start for %s\n' "$task"
  fi
  return 0
}

unknown_model() {
  local answer fields
  answer=$(printf '%s\n' "$1" | sed -n 's/^(whole answer: \(.*\))\r*$/\1/p')
  [ -n "$answer" ] && [ -f "$answer" ] || return 1
  # Orca's help and the read-only verification notes give no error text. Accept only an
  # explicit unknown-model error without a start receipt, never a generic launch failure.
  if [ ! -s "$answer" ]; then
    awk 'NR == 1 && /^[Uu]nknown model([:[:space:]]|$)/ { unknown = 1 }
      END { exit !(NR == 1 && unknown) }' "$retry_tmp/stderr"
    return
  fi
  fields=$(awk -f "$here/json-fields.awk" "$answer" 2>/dev/null) || return 1
  printf '%s\n' "$fields" | awk -F '\t' '
    $1 == "/ok" && $2 == "literal" && $3 == "false" { rejected = 1 }
    $1 == "/result" && $3 != "null" { receipt = 1 }
    $1 == "/error/code" && $3 ~ /^(unknown_model|model_not_found)$/ { unknown = 1 }
    $1 == "/error/message" && $3 ~ /^[Uu]nknown model([:[:space:]]|$)/ { unknown = 1 }
    END { exit !(rejected && unknown && !receipt) }'
}

warn_model_fallback() {
  local provider=${agent:-$prov} tiers folder
  tiers=$(
    for folder in "$dir" "$ws"; do
      awk -f "$here/json-fields.awk" "$folder/.orchestrator.json" 2>/dev/null
    done | MODEL_ID=$model MODEL_AGENT=$provider awk -F '\t' '
      $2 == "string" && $3 == ENVIRON["MODEL_ID"] && split($1, p, "/") == 5 &&
      p[2] == "tiers" && p[3] == ENVIRON["MODEL_AGENT"] && p[5] == "model" && !seen[p[4]]++ {
        printf "%s tiers.%s.%s.model", sep, p[3], p[4]; sep = ","
      }'
  )
  echo "launch.sh: warning: Orca rejected model '$model'; retrying with the $provider default. Check${tiers:- the model passed on the command line or the tier in tiers.$provider}." >&2
}

start_agent() (
  if [ -n "${retry_tmp:-}" ]; then
    [ "$spec_stdin" != 1 ] || exec < "$retry_tmp/spec"
    bash "$here/orca.sh" "$dir" "${launch_command[@]}" "$@" 2> "$retry_tmp/stderr"
    local_rc=$?
    cat "$retry_tmp/stderr" >&2
    exit "$local_rc"
  fi
  exec bash "$here/orca.sh" "$dir" "${launch_command[@]}" "$@"
)

if [ -n "$model" ] || [ "$independent" = 1 ]; then
  retry_tmp=$(mktemp -d) || exit 1
  # Both attempts must receive the same spec when Orca reads it from stdin.
  [ "$spec_stdin" != 1 ] || cat > "$retry_tmp/spec" || exit 1
fi

independent_operation() {
  local op
  op=$(printf '%s\n' "$1" | awk -F '\t' '
    ($1 == "/operationId" || $1 == "/result/operationId" || $1 ~ /^\/error\/.*operationId$/) &&
    $2 == "string" { print $3; exit }')
  if [ -z "$op" ]; then
    op=$(printf '%s\n' "$1" "$out" "$(cat "$retry_tmp/stderr")" |
      sed -n 's/.*--retry-launch[=[:space:]]\{1,\}["'\'']\{0,1\}\([A-Za-z0-9_.:-]\{1,\}\).*/\1/p' | head -1)
  fi
  printf '%s\n' "$op"
}

read_independent_receipt() {
  local answer
  answer=$(printf '%s\n' "$1" | sed -n 's/^(whole answer: \(.*\))\r*$/\1/p')
  [ -s "$answer" ] && awk -f "$here/json-fields.awk" "$answer" 2>/dev/null
}

record_sub() {
  local target=${worktree#path:} handle=$1 orca_task=$2 terminal=$3 pane=$4
  local metadata conversation="" attempt
  [[ "$worktree" == path:?* ]] && [ "$remote_worker" = 0 ] || return 0
  target=${target//$'\r'/}; target=${target//\\//}
  target=$(CDPATH= cd -- "$target" 2>/dev/null && (pwd -W 2>/dev/null || pwd)) || return 0
  [ -f "$target/.orchestrator.json" ] || return 0
  flat "$target/.orchestrator.json" | grep -Eq '"level"[[:space:]]*:[[:space:]]*"sub"' || return 0
  [ -n "$handle" ] && [ -n "$terminal" ] || return 0
  for attempt in 1 2 3; do
    if conversation=$(bash "$here/conversation.sh" "$agent" "$target" "$terminal" "$started"); then break; fi
    [ "$attempt" = 3 ] || sleep 1
  done
  metadata="$agent · model=${model:--} · conversation=${conversation:-pending} · terminal=$terminal · started=$started"
  [ -z "$pane" ] || metadata+=" · pane=$pane"
  bash "$here/record.sh" session open "$dir" - "$handle" "${orca_task:--}" "${target##*/}" "$target" sub "$metadata" ||
    echo "launch.sh: could not record sub session $handle" >&2
}

report_independent() {
  local fields=$1 op=$2 term pane id attempt
  term=$(printf '%s\n' "$fields" | awk -F '\t' '$1 == "/result/outcome/handle" && $2 == "string" { print $3 }')
  pane=$(printf '%s\n' "$fields" | awk -F '\t' '$1 == "/result/outcome/paneKey" && $2 == "string" { print $3 }')
  if [ -z "$term" ] || [ -z "$pane" ] || [ -z "$op" ]; then
    echo "launch.sh: Orca returned no complete terminal receipt; reconcile the launch before retrying" >&2
    return 1
  fi
  printf 'session: term=%s pane=%s op=%s\n' "$term" "$pane" "$op"
  for attempt in 1 2 3 4 5; do
    if id=$(bash "$here/session.sh" pane "$pane" "$worktree"); then
      printf 'session-id: %s\n' "$id"
      record_sub "orca_session_id:${id#orca_session_id:}" "$op" "$term" "$pane"
      return 0
    fi
    [ "$attempt" = 5 ] || sleep 5
  done
  printf 'session-id: pending (orca agent list --worktree %s)\n' "$worktree"
  record_sub "$term" "$op" "$term" "$pane"
}

if [ "$replace_dead" = 1 ] && [[ "$worktree" == path:?* ]]; then
  replaced_folder=${worktree#path:}
  replaced_folder=${replaced_folder//$'\r'/}; replaced_folder=${replaced_folder//\\//}
  if [ -e "$replaced_folder/state/lock.md" ]; then
    replaced_folder=$(CDPATH= cd -- "$replaced_folder" && (pwd -W 2>/dev/null || pwd)) || exit 1
    bash "$here/session.sh" replace-lock "$replaced_folder" || {
      printf 'launch.sh: could not verify a dead lock owner in %s.\n' "$replaced_folder" >&2
      exit 1
    }
  fi
fi

started=$(date +%s)
out=$(start_agent "$@"); rc=$?
operation=""
if [ "$independent" = 1 ]; then
  receipt=$(read_independent_receipt "$out")
  operation=$(independent_operation "$receipt")
fi
if [ "$rc" != 0 ] && [ -n "$model" ] && [ -z "$operation" ] && unknown_model "$out"; then
  warn_model_fallback
  model=""
  set -- "${default_start[@]}"
  out=$(start_agent "$@"); rc=$?
  if [ "$independent" = 1 ]; then
    receipt=$(read_independent_receipt "$out")
    operation=$(independent_operation "$receipt")
  fi
fi
printf '%s\n' "$out"
if [ "$independent" = 0 ]; then
  record_launch "$out" "$@"
  if [ "$rc" = 0 ]; then
    drop_queued_start "$@"
    if [ -n "$agent" ] && [[ "$worktree" == path:?* ]]; then
      receipt=$(read_independent_receipt "$out")
      read -r dispatch task terminal < <(awk -F '\t' '
        $1 == "/result/dispatchId" { dispatch = $3 }
        $1 == "/result/taskId" { task = $3 }
        $1 == "/result/terminal" { terminal = $3 }
        END { print dispatch, (task == "" ? "-" : task), terminal }' <<< "$receipt")
      record_sub "$dispatch" "$task" "$terminal" ""
    fi
  fi
elif [ "$rc" = 0 ]; then
  # The start is done: other launches need not wait for the session id lookup.
  bash "$here/lock.sh" drop "$lock" --pid $$
  report_independent "$receipt" "$operation" || rc=$?
elif [ -n "$operation" ]; then
  printf 'operationId: %s\nRetry from the same directory and host: MSYS_NO_PATHCONV=1' "$operation"
  printf ' %q' orca "${launch_command[@]}" "$@" --retry-launch "$operation"
  printf '\n'
fi
exit "$rc"
