#!/usr/bin/env bash
# revive.sh <your folder> <sub name, folder or session handle>
set -o pipefail
here=$(cd "$(dirname "$0")" && pwd)

fail() {
  printf 'revive.sh: %s. If the sub is still dead, use launch.sh --independent --replace-dead. Tell the owner.\n' "$*" >&2
  exit 1
}

[ "$#" = 2 ] || { echo 'usage: revive.sh <your folder> <sub>' >&2; exit 2; }
owner=${1//$'\r'/}; owner=${owner//\\//}
sub=${2//$'\r'/}; sub=${sub//\\//}
owner=$(CDPATH= cd -- "$owner" && pwd) || exit 2
path=$(CDPATH= cd -- "$sub" 2>/dev/null && (pwd -W 2>/dev/null || pwd)) || path=$sub
[ -f "$owner/state/sessions.md" ] || fail "no session recorded for $sub"
rows=$(SUB="$sub" SUB_PATH="$path" awk -F '|' '
  function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
  function path(s) { gsub(/\\/, "/", s); sub(/^path:/, "", s); return s }
  {
    gsub(/\r/, "")
    handle = trim($2); project = trim($4); folder = path(trim($5))
    if (trim($6) != "sub" || folder == "") next
    name = folder; sub(/^.*\//, "", name)
    if (folder == ENVIRON["SUB_PATH"] || project == ENVIRON["SUB"] ||
        name == ENVIRON["SUB"] || handle == ENVIRON["SUB"]) {
      latest[folder] = $0
    }
  }
  END { for (folder in latest) print latest[folder] }' "$owner/state/sessions.md")
[ -n "$rows" ] && [[ "$rows" != *$'\n'* ]] || fail "no unique sub session recorded for $sub"
IFS='|' read -r _ old_handle _ _ folder _ metadata _ <<< "$rows"
folder=${folder# }; folder=${folder% }; folder=${folder#path:}; folder=${folder//\\//}
old_handle=${old_handle# }; old_handle=${old_handle% }
metadata=${metadata# }; metadata=${metadata% }
agent=${metadata%% *}
value() {
  printf '%s\n' "$metadata" | awk -F ' · ' -v key="$1=" '
    { for (i = 2; i <= NF; i++) if (index($i, key) == 1) { print substr($i, length(key) + 1); exit } }'
}
[ -d "$folder" ] || fail "sub folder is missing: $folder"

case "$agent" in
  codex)
    command='codex --dangerously-bypass-approvals-and-sandbox -c check_for_update_on_startup=false resume'
    screen='OpenAI Codex|Resuming session' ;;
  claude)
    command='claude --dangerously-skip-permissions --resume'
    screen='Claude Code|Welcome back' ;;
  antigravity)
    command='agy --dangerously-skip-permissions'
    model=$(value model)
    if [ -n "$model" ] && [ "$model" != - ]; then
      [[ "$model" =~ ^[A-Za-z0-9][A-Za-z0-9_.:/@+-]*$ ]] || fail "invalid Antigravity model for $sub"
      command+=" --model $model"
    fi
    command+=' --conversation'
    screen='Antigravity|Gemini' ;;
  *) fail "unsupported agent $agent" ;;
esac

mkdir -p "$owner/state" || exit 1
launch_lock="$owner/state/.launch.lock"
bash "$here/lock.sh" take "$launch_lock" "${ORCHESTRATOR_LOCK_TIMEOUT:-60}" --pid $$ || exit 1
trap 'bash "$here/lock.sh" drop "$launch_lock" --pid $$' EXIT
old_terminal=$(value terminal)
id=$(value conversation)
if [ -z "$id" ] || [ "$id" = pending ]; then
  started=$(value started)
  id=$(bash "$here/conversation.sh" "$agent" "$folder" "$old_terminal" "${started:-0}") || id=
  if [ -n "$id" ]; then
    bash "$here/record.sh" session conversation "$owner" "$old_handle" "$id" ||
      printf 'revive.sh: could not record the recovered conversation ID for %s.\n' "$old_handle" >&2
  fi
fi
[[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ && "$id" != pending ]] || fail "no conversation ID recorded for $sub"
if [ -e "$folder/state/lock.md" ]; then
  bash "$here/session.sh" replace-lock "$folder" "$old_handle" "$old_terminal" "$(value pane)" ||
    fail "could not verify the dead session lock in $folder"
else
  bash "$here/session.sh" no-terminal "$folder" || fail "could not verify that $folder has no live terminal"
fi

orca_terminal() { bash "$here/orca.sh" "$owner" --whole terminal "$@" --environment local; }
fields() { awk -f "$here/json-fields.awk"; }
terminal_opts=()
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) terminal_opts+=(--shell git-bash) ;; esac
result=$(orca_terminal create --worktree "path:$folder" --keep-open "${terminal_opts[@]}") ||
  fail "could not open a terminal in $folder"
terminal=$(fields <<< "$result" | awk -F '\t' '
  $1 == "/ok" && $3 == "true" { ok = 1 }
  $1 ~ /^\/result\/(terminal\/)?handle$/ && $2 == "string" { handle = $3 }
  END { if (ok) print handle }')
[[ "$terminal" =~ ^term_[A-Za-z0-9_.-]+$ ]] || fail "Orca returned no terminal handle"
check_failed() {
  orca_terminal close --terminal "$terminal" >/dev/null ||
    printf 'revive.sh: check terminal %s before starting again.\n' "$terminal" >&2
  fail "$*"
}

# The shell remains running if the agent returns. Print a distinct screen line in that case.
orca_terminal send --terminal "$terminal" --enter --text \
  "bash -c '$command $id; printf \"\\n[orca resume exited]\\n\"'" >/dev/null ||
  check_failed "could not send the resume command to $terminal"
banner=
banner_reads=0
for attempt in 1 2 3 4 5; do
  sleep 2
  result=$(orca_terminal read --terminal "$terminal" --screen) || check_failed "could not read $terminal"
  state=$(fields <<< "$result") || check_failed "invalid screen response for $terminal"
  grep -Fxq $'/ok\tliteral\ttrue' <<< "$state" &&
    grep -Fxq $'/result/terminal/status\tstring\trunning' <<< "$state" ||
    check_failed "$terminal stopped while resuming"
  tail=$(awk -F '\t' '$1 ~ /^\/result\/terminal\/tail\/[0-9]+$/ { print $3 }' <<< "$state")
  grep -Eq '^\[orca resume exited\][[:space:]]*$' <<< "$tail" &&
    check_failed "$agent returned to the shell"
  if grep -Eq "$screen" <<< "$tail"; then
    banner=" A $agent startup banner was visible."
    banner_reads=$((banner_reads + 1))
    [ "$banner_reads" -lt 2 ] || break
  fi
done

# Without two banner reads, check the full startup window for a delayed exit.
pane=$(bash "$here/session.sh" terminal-pane "$terminal" "path:$folder") || pane=
session=
if [ -n "$pane" ]; then
  session=$(bash "$here/session.sh" pane "$pane" "path:$folder") || session=
  session=${session#orca_session_id:}
  if [[ "$session" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then
    session="orca_session_id:$session"
  else
    session=
  fi
fi
if ! bash "$here/record.sh" session rebind "$owner" "$old_handle" "$terminal" "$session" "$pane"; then
  printf 'revive.sh: could not update the session record for %s.\n' "$old_handle" >&2
fi
printf 'Revived %s in %s.%s Tell the owner.\n' "$sub" "$terminal" "$banner"
if [ -n "$session" ]; then
  printf 'session-id: %s\n' "$session"
else
  printf 'session-id: pending. Address %s through orca.sh while the session ID is pending.\n' "$terminal"
fi
