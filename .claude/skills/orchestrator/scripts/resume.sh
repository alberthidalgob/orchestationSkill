#!/usr/bin/env bash
# resume.sh: the automatic resume after a usage limit (references/context.md, "Resuming on its own").
#
#   resume.sh <workspace> <resume time, ISO> [<command>...]   queue a command, schedule the resume
#   resume.sh <workspace> --run                              what the scheduled run does
#
# <workspace> is the super's folder. A start refused by launch.sh calls it itself with its
# own launch.sh command; a session that hit the limit mid-work (or the super for it) calls it
# with no command, only to have the resume scheduled. One resume per workspace: the queue
# is state/resume-queue.sh and the automation's ID is in state/.resume-automation. A later
# call adds its command to the queue and keeps the automation that is already there, unless
# that one is gone or set later than this call's time, then it is replaced by one at this time.
#
# The automation is one Orca run at the resume time: in the super bot's chat when
# .orchestrator.json names it ("bot": "<name>"; --once --by), otherwise a new Claude session in
# the workspace (strong tier; a cron with the day and the month, as --once is for bots only). Its prompt runs `resume.sh <workspace> --run`, which removes the automation,
# reruns every queued command (each through launch.sh, which queues it again if it is still
# refused), and prints what it did; the session then resumes the workspace as context.md says.
# Prints "resume-at: <ISO time>" and "resume-automation: <id>". Exit 1 if Orca refused.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: resume.sh <workspace> <ISO time> [<command>...] | resume.sh <workspace> --run" >&2; exit 2; }
[ $# -ge 2 ] || usage
ws=$(printf '%s' "$1" | tr '\\' '/'); shift
[ -f "$ws/.orchestrator.json" ] || { echo "resume.sh: no .orchestrator.json in $ws" >&2; exit 1; }
mkdir -p "$ws/state"
queue="$ws/state/resume-queue.sh"; idf="$ws/state/.resume-automation"
cfg=$(tr -d '\r\n' < "$ws/.orchestrator.json")
orca_() { bash "$here/orca.sh" "$ws" "$@"; }

if [ "$1" = "--run" ]; then
  if [ -f "$idf" ]; then
    read -r id _ < "$idf"; [ -n "$id" ] && orca_ automations remove "$id" >/dev/null 2>&1
    rm -f "$idf"; echo "removed the resume automation ${id:-?}"
  fi
  [ -s "$queue" ] || { echo "queue empty: resume the workspace (context.md, 'After a crash or restart, resume')"; exit 0; }
  run="$queue.running"; mv "$queue" "$run"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    echo "rerun: $line"; bash -c "$line"; echo "exit: $?"
  done < "$run"
  rm -f "$run"
  exit 0
fi

at=$1; shift
epoch=$(date -d "$at" +%s 2>/dev/null) || { echo "resume.sh: not a time: $at" >&2; exit 2; }
now=$(date +%s); [ "$epoch" -lt $((now + 60)) ] && epoch=$((now + 60))
iso=$(date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ)

if [ $# -gt 0 ]; then
  line=$(printf '%q ' "$@"); line=${line% }
  grep -qxF -- "$line" "$queue" 2>/dev/null || printf '%s\n' "$line" >> "$queue"
fi

if [ -f "$idf" ]; then
  read -r id old < "$idf"
  if [ -n "$id" ] && orca automations list --json 2>/dev/null | grep -q "$id"; then
    oe=$(date -d "$old" +%s 2>/dev/null || echo 0)
    if [ "$oe" -le "$epoch" ]; then echo "resume-at: $old"; echo "resume-automation: $id (kept)"; exit 0; fi
    orca_ automations remove "$id" >/dev/null 2>&1
  fi
  rm -f "$idf"
fi

bot=$(printf '%s' "$cfg" | grep -o '"bot" *: *"[^"]*"' | head -1 | sed 's/.*: *"//; s/"$//')
prompt="Usage window turned. Run: bash ~/.claude/skills/orchestrator/scripts/resume.sh $ws --run (it removes this automation and reruns the queued starts through launch.sh). Then resume the workspace as references/context.md says ('After a crash or restart, resume'): relaunch only what is gone, never a second session of a live sub. Tell the user what was relaunched and what was refused again."
name="orchestrator: resume after the usage limit"
if [ -n "$bot" ]; then
  out=$(orca_ automations create --name "$name" --bot "$bot" --runs-in chat --once --by "$iso" --prompt "$prompt" --json 2>&1)
else
  model=$(printf '%s' "$cfg" | grep -o '"strong" *: *{[^}]*}' | head -1 | grep -o '"model" *: *"[^"]*"' | sed 's/.*: *"//; s/"$//')
  # --once is for bots only: a cron with the day and the month, which --run removes first
  cron=$(date -d "@$epoch" +"%-M %-H %-d %-m *")
  out=$(orca_ automations create --name "$name" --provider claude --workspace "path:$ws" --trigger "$cron" ${model:+--extra-agent-args="--model $model"} --prompt "$prompt" --json 2>&1)
fi
# the first "id" is the request's, the second the automation's
id=$(printf '%s' "$out" | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | sed -n 2p)
if [ -z "$id" ]; then echo "resume.sh: Orca did not create the automation: $out" >&2; echo "resume-at: $iso"; exit 1; fi
printf '%s %s\n' "$id" "$iso" > "$idf"
echo "resume-at: $iso"; echo "resume-automation: $id"
exit 0
