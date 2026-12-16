#!/usr/bin/env bash
# orca.sh: run one Orca command for an orchestrator, record it and give back only what matters
# (references/context.md, "Keep the context from growing"; references/orca-commands.md, debug mode).
#
#   orca.sh <folder> [--whole] [--pile-item <id> [--keep-open]] <orca arguments...>
#   orca.sh <folder> orchestration worker-start --spec-file s.md --task-title "T-1" ...
#
# It adds --json (or --format for orchestration check) and pins orchestration, automations and agent (not agent hooks) to
# --environment local unless a target is given, so an ORCA_ENVIRONMENT in the shell never reroutes it.
# It runs orca with MSYS_NO_PATHCONV=1 (Git Bash would turn "/clear" or "/x" into
# a Windows path, SI-015), saves the whole answer to a file of its own, and prints:
#   - for a successful action: one line of key fields (IDs, state and recovery details
#     among them) and the path of the whole answer;
#   - for a read, a failed command or with --whole: the whole answer.
# An action still prints the saved path on failure so replay can recognize an Orca call.
# A leading wrapper --full is a deprecated alias for --whole. Later flags go to Orca.
# A read is known by its command words (the arguments before the first flag), never by a flag's
# value: "send --type status" is an action. Orca's stderr is kept apart from the answer, and is
# shown only when the command failed. After a successful local send to a session ID, warn
# if a complete inventory no longer lists it.
# In debug mode ("debug": true in the folder's .orchestrator.json) it queues the command and the
# key fields for record.sh flush to write to reports/debug.log.
# The exit code is orca's. Never put a secret in a command: it would be logged.
# Only bash, awk, grep, tr, cut, tail, mktemp, find, and cygpath on Windows.

export PATH="/usr/bin:/bin:$PATH"
here=$(cd "$(dirname "$0")" && pwd)

[ $# -ge 2 ] || { echo "usage: orca.sh <folder> [--whole] <orca arguments...>" >&2; exit 2; }
d=$(printf '%s' "$1" | tr '\\' '/'); shift
[ -f "$d/.orchestrator.json" ] || { echo "orca.sh: not an orchestrator folder: $d" >&2; exit 2; }
whole=0
case "$1" in --whole|--full) whole=1; shift ;; esac
pile_item=; pile_keep=0
if [ "${1:-}" = --pile-item ]; then
  pile_item=${2:-}; shift
  [[ "$pile_item" =~ ^P-[A-Za-z0-9_-]+-[0-9]+$ ]] || { echo 'orca.sh: expected a pile item ID' >&2; exit 2; }
  shift
  if [ "${1:-}" = --keep-open ]; then pile_keep=1; shift; fi
  case "${1:-} ${2:-}" in
    'orchestration send'|'orchestration reply') ;;
    *) echo 'orca.sh: --pile-item needs orchestration send or reply' >&2; exit 2 ;;
  esac
  bash "$here/pile.sh" show "$d" "$pile_item" >/dev/null || exit 2
fi

args=("$@"); json=0; format=0; targeted=0
for a in "${args[@]}"; do
  case "$a" in
    --json) json=1 ;;
    --format) format=1 ;;
    --environment|--environment=*|--on|--on=*) targeted=1 ;;
  esac
done
if [ "$json" = 0 ]; then
  if [ "${1:-} ${2:-}" = 'orchestration check' ]; then
    [ "$format" = 1 ] || args+=(--format)
  else
    args+=(--json)
  fi
fi
# Every command whose --help lists --environment is pinned to this machine unless the caller
# names a target: orchestration, automations, and agent (not agent hooks, which has no such flag).
pin=0
case "${1:-}" in
  orchestration|automations) pin=1 ;;
  agent) case "${2:-}" in hooks) ;; *) pin=1 ;; esac ;;
esac
if [ "$pin" = 1 ] && [ "$targeted" = 0 ]; then
  args+=(--environment local)
fi

for a in "$@"; do
  case "$a" in -*) break ;; check|worker-read|worker-show|worker-list|read|list|show|inbox|status|get) whole=1 ;; esac
done

tmpd="${TMPDIR:-/tmp}/orca-answers"; mkdir -p "$tmpd"
find "$tmpd" -type f -mmin +1440 -delete 2>/dev/null   # answers are kept for one day
last=$(mktemp "$tmpd/answer-XXXXXX.json")   # one file per call: parallel calls never overwrite each other
err=$(mktemp "$tmpd/stderr-XXXXXX.txt")

session_terminal() {
  local pane terminals
  pane=$(bash "$here/session.sh" pane-for-id "$1") || return 1
  terminals=$(MSYS_NO_PATHCONV=1 orca terminal list --environment local --json) || return 1
  printf '%s\n' "$terminals" | awk -f "$here/json-fields.awk" | PANE="$pane" awk -F '\t' '
    $1 == "/ok" && $2 == "literal" && $3 == "true" { ok = 1 }
    $1 ~ /^\/result\/terminals\/[0-9]+\/(handle|tabId|leafId|state)$/ && $2 == "string" {
      split($1, path, "/"); rows[path[4],path[5]] = $3; seen[path[4]] = 1
    }
    END {
      for (i in seen) {
        if (rows[i,"tabId"] ":" rows[i,"leafId"] != ENVIRON["PANE"] || rows[i,"state"] == "exited") continue
        handle = rows[i,"handle"]
        matches++
      }
      if (!ok || matches != 1 || handle !~ /^term_[A-Za-z0-9_.-]+$/) exit 1
      print handle
    }'
}

fill_session_id() {
  local terminal=$1 row folder pane id
  [ -f "$d/state/sessions.md" ] || return 0
  row=$(awk -F '|' -v terminal="$terminal" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    trim($2) == terminal && trim($6) == "sub" {
      count++
      folder = trim($5)
      sub(/^path:/, "", folder)
      gsub(/\\/, "/", folder)
      n = split(trim($7), fields, " · ")
      for (i = 2; i <= n; i++) {
        if (fields[i] ~ /^pane=/) pane = substr(fields[i], 6)
      }
    }
    END { if (count == 1 && folder != "" && pane != "") printf "%s\t%s\n", folder, pane }
  ' "$d/state/sessions.md") || return 0
  [ -n "$row" ] || return 0
  IFS=$'\t' read -r folder pane <<< "$row"
  id=$(bash "$here/session.sh" pane "$pane" "path:$folder" </dev/null) || return 0
  id=${id#orca_session_id:}
  [[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || return 0
  bash "$here/record.sh" session rebind "$d" "$terminal" "$terminal" "orca_session_id:$id" "$pane" </dev/null >&2 ||
    printf 'orca.sh: could not record the session ID for %s.\n' "$terminal" >&2
}

parse_args() {
  local i arg value prefix
  for ((i=2; i<${#args[@]}; i++)); do
    arg=${args[i]}
    case "$arg" in
      --) break ;;
      --to) i=$((i + 1)); send_to=$i; to_prefix= ;;
      --to=*) send_to=$i; to_prefix=--to= ;;
      --body-file|--body-file=*|--spec-file|--spec-file=*)
        prefix=
        if [[ "$arg" == *=* ]]; then
          prefix=${arg%%=*}=
          value=${arg#*=}
        else
          i=$((i + 1))
          [ "$i" -lt "${#args[@]}" ] || break
          value=${args[i]}
        fi
        if [[ "$value" == /* && ( "$OSTYPE" == msys* || "$OSTYPE" == cygwin* ) ]]; then
          value=$(cygpath -m -- "${value//$'\r'/}") || return 1
        fi
        args[i]="$prefix$value"
        case "$arg" in --body-file|--body-file=*) body_file=$value ;; esac ;;
      --on|--on-client|--pairing-code) i=$((i + 1)); local_send=0 ;;
      --on=*|--on-client=*|--pairing-code=*) local_send=0 ;;
      --help|--help=*) local_send=0 ;;
      --environment) i=$((i + 1)); [ "${args[i]}" = local ] || local_send=0 ;;
      --environment=local) ;;
      --environment=*) local_send=0 ;;
      --chat|--item|--file|--run|--from|--subject|--body|--type|--priority|\
      --thread-id|--payload|--task-id|--dispatch-id|--dispatch-capability|--retry-request|--outcome|\
      --files-modified|--report-path|--phase|--id|--delivery|--for|--spec|--task|--agent|--worktree|\
      --terminal|--model|--effort|--task-title|--deps|--parent|--name|--repo|--base-branch|\
      --display-name|--comment|--setup|--retry-of|--timeout-ms|--surface|--prompt) i=$((i + 1)) ;;
    esac
  done
}

run_orca() {
  if [ -n "$send_input" ]; then
    MSYS_NO_PATHCONV=1 orca "$@" < "$send_input" > "$last" 2> "$err"
  else
    MSYS_NO_PATHCONV=1 orca "$@" > "$last" 2> "$err"
  fi
}

send_to=; to_prefix=; body_file=; session=; send_input=; local_send=1
parse_args || exit 1
if [ "${1:-} ${2:-}" = 'orchestration send' ]; then
  [ -z "$send_to" ] || session=${args[send_to]#"$to_prefix"}
  if [ "$local_send" = 1 ] && [[ "$session" =~ ^term_[A-Za-z0-9_.-]+$ ]]; then
    fill_session_id "$session"
  fi
  if [[ "$session" == orca_session_id:?* ]] && [ "$body_file" = - ]; then
    # Keep the stdin body available if the recipient needs a second attempt.
    send_input=$(mktemp "$tmpd/body-XXXXXX") || exit 1
    trap 'rm -f -- "$send_input"' EXIT
    cat > "$send_input" || exit 1
  fi
fi

run_orca "${args[@]}"; rc=$?
if [ "$rc" != 0 ] && [[ "$session" == orca_session_id:?* ]] &&
   awk -f "$here/json-fields.awk" "$last" | grep -Fxq $'/error/code\tstring\tsession_caller_terminal_agent' &&
   handle=$(session_terminal "$session" 2>/dev/null); then
  retry=("${args[@]}")
  retry[send_to]="$to_prefix$handle"
  printf 'orca.sh: retrying the send to terminal %s\n' "$handle" >&2
  run_orca "${retry[@]}"; rc=$?
fi

# Failed sends can already report session_caller_not_live. Only an accepted send can be waiting
# in the inbox, and only the local agent inventory can confirm a local session is absent.
if [ "$rc" = 0 ] && [ "$local_send" = 1 ] && [[ "$session" == orca_session_id:?* ]]; then
  alive=0
  bash "$here/session.sh" alive "$session" </dev/null >/dev/null 2>&1 || alive=$?
  if [ "$alive" = 1 ]; then
    printf 'orca.sh: Session %s is not running. The message waits in its inbox. Relaunch the sub with launch.sh to read it (references/create-sub-orchestrator.md).\n' "$session" >&2
  fi
fi

pile_close_failed=0
if [ "$rc" = 0 ] && [ -n "$pile_item" ] && [ "$pile_keep" = 0 ] &&
   awk -f "$here/json-fields.awk" "$last" | grep -Fxq $'/ok\tliteral\ttrue'; then
  bash "$here/pile.sh" close-if-open "$d" answered "$pile_item" >&2 || pile_close_failed=1
fi

errs=$(grep -v 'crashpad' "$err")   # a harmless Windows crash-reporter notice
rm -f "$err"

debug=0
grep -q -E '"debug"[[:space:]]*:[[:space:]]*true' "$d/.orchestrator.json" 2>/dev/null && debug=1
if [ "$debug" = 1 ] || { [ "$whole" = 0 ] && [ "$rc" = 0 ]; }; then
  fields=$(awk -v compact=1 -f "$here/json-fields.awk" "$last" 2>/dev/null)
  [ -n "$fields" ] || fields="exit=$rc $( { cat "$last"; printf ' %s' "$errs"; } | tr '\r\n' '  ' | cut -c1-200)"
fi
if [ "$debug" = 1 ]; then
  logged=orca; value_of=
  for a in "${args[@]}"; do
    first=${a%%$'\n'*}
    shown=$a
    case "$value_of" in
      --body) shown="<body: ${#a} chars, first line: \"${first:0:80}\">" ;;
      --body-file|--spec-file) ;;
      *) [[ "$a" == *$'\n'* ]] && shown="$first …" ;;
    esac
    if [ -n "$value_of" ]; then
      value_of=
    else
      case "$a" in --body|--body-file|--spec-file) value_of=$a ;; esac
    fi
    logged="$logged $shown"
  done
  logged=${logged//$'\t'/ }
  logged=${logged//$'\r'/ }
  fields=${fields//$'\t'/ }
  fields=${fields//$'\r'/ }
  bash "$here/record.sh" --queue debug "$d" "$logged" "$fields" >/dev/null 2>&1 || true
fi

[ "$rc" != 0 ] && [ -n "$errs" ] && printf '%s\n' "$errs" >&2
if [ "$whole" = 1 ]; then
  cat "$last"
else
  if [ "$rc" = 0 ]; then
    printf '%s\n' "$fields"
  else
    cat "$last"
    # The path marker below must start on its own line, even for unterminated output.
    [ -z "$(tail -c 1 "$last")" ] || printf '\n'
  fi
  answer_path=$(cygpath -m "$last" 2>/dev/null) || answer_path=$last
  printf '(whole answer: %s)\n' "$answer_path"
fi
if [ "$pile_close_failed" = 1 ]; then
  printf 'orca.sh: mail was sent, but %s could not be closed.\n' "$pile_item" >&2
  exit 1
fi
exit $rc
