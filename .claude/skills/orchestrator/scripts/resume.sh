#!/usr/bin/env bash
# resume.sh: the automatic resume after a usage limit (references/context.md, "Resuming on its own").
#
#   resume.sh <workspace> [--provider P] <resume time, ISO> [<command>...]   queue, schedule
#   resume.sh <workspace> --run [P]                                          what the run does
#
# P is the agent whose limit stopped the work: claude (the default), codex or antigravity.
# Each provider has its own limit and its own reset, so each has its own queue and its own
# automation, at its own time: claude in state/resume-queue.sh and state/.resume-automation,
# any other in state/resume-queue-P.sh and state/.resume-automation-P.
# <workspace> is the super's folder. A start refused by launch.sh calls it itself with its
# own launch.sh command; a session that hit the limit mid-work (or the super for it) calls it
# with no command, only to have the resume scheduled. A later call for the same provider adds
# its command to that queue and keeps the automation that is already there, unless that one
# is gone or set later than this call's time, then it is replaced by one at this time.
#
# The automation is one Orca run at the resume time: in the super bot's chat when
# .orchestrator.json names it ("bot": "<name>"; --once --by), otherwise a new super session in
# the workspace (default standard tier; a cron with the day and month, as --once is for bots only).
# Its prompt runs `resume.sh <workspace> --run P`, which removes the automation,
# reruns every queued command of P (each through launch.sh, which queues it again if it is
# still refused), and prints what it did; the session then resumes the workspace as context.md says.
# Prints "resume-at: <ISO time>" and "resume-automation: <id>". Exit 1 if Orca refused.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: resume.sh <workspace> [--provider claude|codex|antigravity] <ISO time> [<command>...] | resume.sh <workspace> --run [<provider>]" >&2; exit 2; }
[ $# -ge 2 ] || usage
ws=$(printf '%s' "$1" | tr '\\' '/'); shift
[ -f "$ws/.orchestrator.json" ] || { echo "resume.sh: no .orchestrator.json in $ws" >&2; exit 1; }
prov=claude; run=0
if [ "$1" = "--run" ]; then run=1; prov=${2:-claude}
elif [ "$1" = "--provider" ]; then [ $# -ge 3 ] || usage; prov=$2; shift 2; fi
case "$prov" in claude|codex|antigravity) ;; *) usage ;; esac
sfx=""; [ "$prov" = claude ] || sfx="-$prov"
mkdir -p "$ws/state"
queue="$ws/state/resume-queue$sfx.sh"; idf="$ws/state/.resume-automation$sfx"
cfg=$(awk -f "$here/json-fields.awk" "$ws/.orchestrator.json") || exit 1
field() { printf '%s\n' "$cfg" | awk -F '\t' -v path="$1" '$1 == path && $2 == "string" { print $3 }'; }
orca_() { bash "$here/orca.sh" "$ws" "$@"; }

if [ "$run" = 1 ]; then
  echo "provider: $prov"
  if [ -f "$idf" ]; then
    read -r id _ < "$idf"; [ -n "$id" ] && orca_ automations remove "$id" >/dev/null 2>&1
    rm -f "$idf"; echo "removed the resume automation ${id:-?}"
  fi
  [ -s "$queue" ] || { echo "queue empty: resume the workspace (context.md, 'After a crash or restart, resume')"; exit 0; }
  rf="$queue.running"; mv "$queue" "$rf"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    echo "rerun: $line"; bash -c "$line"; echo "exit: $?"
  done < "$rf"
  rm -f "$rf"
  exit 0
fi

[ $# -ge 1 ] || usage; at=$1; shift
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

bot=$(field /bot)
prompt="The $prov usage window turned. Run: bash ~/.claude/skills/orchestrator/scripts/resume.sh $ws --run $prov (it removes this automation and reruns the queued starts through launch.sh). Then resume the workspace as references/context.md says ('After a crash or restart, resume'): relaunch only what is gone, never a second session of a live sub. Tell the user what was relaunched and what was refused again."
name="orchestrator: resume after the $prov usage limit"
if [ -n "$bot" ]; then
  out=$(orca_ automations create --name "$name" --bot "$bot" --runs-in chat --once --by "$iso" --prompt "$prompt" --json 2>&1)
else
  agent=$(field /agents/super/agent)
  [ -n "$agent" ] || agent=$(field /agents/default/agent)
  agent=${agent:-claude}
  tier=$(field /agents/super/tier)
  tier=${tier:-standard}
  model=$(field "/tiers/$agent/$tier/model")
  effort=$(field "/tiers/$agent/$tier/effort")
  if ! [[ "$model" =~ ^[[:alnum:]_./:+-]+$ && "$effort" =~ ^[[:alnum:]_-]*$ ]]; then
    echo "resume.sh: set a valid model and optional effort at tiers.$agent.$tier" >&2
    exit 1
  fi
  agent_args="--model $model"
  [ -z "$effort" ] || agent_args+=" --effort $effort"
  # --once is for bots only: a cron with the day and the month, which --run removes first
  cron=$(date -d "@$epoch" +"%-M %-H %-d %-m *")
  out=$(orca_ automations create --name "$name" --provider "$agent" --workspace "path:$ws" --trigger "$cron" --extra-agent-args="$agent_args" --prompt "$prompt" --json 2>&1)
fi
# the first "id" is the request's, the second the automation's
id=$(printf '%s' "$out" | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | sed -n 2p)
if [ -z "$id" ]; then echo "resume.sh: Orca did not create the automation: $out" >&2; echo "resume-at: $iso"; exit 1; fi
printf '%s %s\n' "$id" "$iso" > "$idf"
echo "resume-at: $iso"; echo "resume-automation: $id"
exit 0
