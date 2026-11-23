#!/usr/bin/env bash
# resume.sh: the automatic resume after a usage limit (references/context.md, "Resuming on its own").
#
#   resume.sh <workspace> [--provider P] <resume time, ISO> [<command>...]   queue, schedule
#   resume.sh <workspace> --run [P]                                          what the run does
#   resume.sh <workspace> [--provider P] --drop <command>...                 unqueue one command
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
# Its prompt is only "Sigue": the session it wakes finds what to run in its memory reload
# (reload.sh, "Usage limit"): `resume.sh <workspace> --run P`, which removes the automation,
# reruns queued commands in order, and schedules another run if a command refuses on quota
# (exit 3 with the new time in $ORCHESTRATOR_RESUME_QUOTA, as launch.sh and continuation.sh do).
# An unconfirmed dispatch stays in the queue for explicit reconciliation.
# --drop removes a queued command that is not in flight (continuation.sh done, or a wake run by
# hand), and the automation with it when the queue is left empty.
# Prints "resume-at: <ISO time>" and "resume-automation: <id>". Exit 1 if Orca refused.

here=$(cd "$(dirname "$0")" && pwd)
usage() { echo "usage: resume.sh <workspace> [--provider claude|codex|antigravity] <ISO time> [<command>...] | resume.sh <workspace> [--provider P] --drop <command>... | resume.sh <workspace> --run [<provider>]" >&2; exit 2; }
[ $# -ge 2 ] || usage
ws=$(printf '%s' "$1" | tr '\\' '/'); shift
[ -f "$ws/.orchestrator.json" ] || { echo "resume.sh: no .orchestrator.json in $ws" >&2; exit 1; }
prov=claude; run=0; drop=0
if [ "$1" = "--run" ]; then run=1; prov=${2:-claude}
elif [ "$1" = "--provider" ]; then [ $# -ge 3 ] || usage; prov=$2; shift 2; fi
if [ "$run" = 0 ] && [ "${1:-}" = "--drop" ]; then drop=1; shift; fi
case "$prov" in claude|codex|antigravity) ;; *) usage ;; esac
sfx=""; [ "$prov" = claude ] || sfx="-$prov"
mkdir -p "$ws/state"
queue="$ws/state/resume-queue$sfx.sh"; idf="$ws/state/.resume-automation$sfx"
cfg=$(awk -f "$here/json-fields.awk" "$ws/.orchestrator.json") || exit 1
field() { printf '%s\n' "$cfg" | awk -F '\t' -v path="$1" '$1 == path && $2 == "string" { print $3 }'; }
orca_() { bash "$here/orca.sh" "$ws" "$@"; }

lock="$queue.lock"
locked=0
unlock() {
  if [ "$locked" = 1 ]; then rmdir "$lock" || return 1; locked=0; fi
}
trap unlock EXIT
trap 'exit 1' HUP INT TERM
acquire() {
  local i
  for ((i=0; i<60; i++)); do
    if mkdir "$lock" 2>/dev/null; then locked=1; return 0; fi
    sleep 1
  done
  echo "resume.sh: timed out acquiring $lock" >&2
  return 1
}

inflight='# resume-in-flight: '
quota="$queue.quota"
# Replace the head and preserve the tail in one rename. Call with the queue lock held.
replace_head() {
  local tmp rc
  tmp=$(mktemp "$queue.XXXXXX") || return 1
  {
    if [ $# -gt 0 ]; then printf '%s\n' "$1"; fi &&
    tail -n +2 "$queue"
  } > "$tmp" && mv -f "$tmp" "$queue"
  rc=$?
  [ "$rc" = 0 ] || rm -f "$tmp"
  return "$rc"
}

read_head() {
  if [ -s "$queue.running" ]; then
    echo "resume.sh: reconcile the interrupted legacy batch in $queue.running before replay" >&2
    return 1
  fi
  line=
  if [ -s "$queue" ]; then IFS= read -r line < "$queue" || [ -n "$line" ]; fi
  if [[ "$line" == "$inflight"* ]]; then
    echo "resume.sh: reconcile the in-flight entry in $queue before replay" >&2
    return 1
  fi
}

if [ "$run" = 1 ]; then
  acquire || exit 1
  read_head || exit 1
  echo "provider: $prov"
  if [ -f "$idf" ]; then
    read -r id _ < "$idf"; [ -n "$id" ] && orca_ automations remove "$id" >/dev/null 2>&1
    rm -f "$idf"; echo "removed the resume automation ${id:-?}"
  fi
  while [ -s "$queue" ]; do
    if [ -z "$line" ]; then replace_head || exit 1; read_head || exit 1; continue; fi
    rm -f "$quota" || exit 1
    replace_head "$inflight$line" || exit 1
    unlock || exit 1
    echo "rerun: $line"
    ORCHESTRATOR_RESUME_QUOTA="$quota" bash -c "$line"
    rc=$?
    echo "exit: $rc"
    acquire || exit 1
    if [ "$rc" = 0 ]; then
      replace_head || exit 1
    elif [ "$rc" = 3 ] && [ -s "$quota" ]; then
      IFS= read -r next < "$quota" || exit 1
      replace_head "$line" || exit 1
      rm -f "$quota" || exit 1
      unlock || exit 1
      bash "$here/resume.sh" "$ws" --provider "$prov" "$next"
      exit $?
    else
      echo "resume.sh: replay failed; reconcile the in-flight entry in $queue before replay" >&2
      exit "$rc"
    fi
    read_head || exit 1
  done
  echo "queue empty: resume the workspace (context.md, 'After a crash or restart, resume')"
  exit 0
fi

if [ "$drop" = 1 ]; then
  [ $# -ge 1 ] || usage
  line=$(printf '%q ' "$@"); line=${line% }
  acquire || exit 1
  if [ -f "$queue" ] && grep -qxF -- "$line" "$queue"; then
    tmp=$(mktemp "$queue.XXXXXX") || exit 1
    { grep -vxF -- "$line" "$queue" || [ $? = 1 ]; } > "$tmp" && mv -f "$tmp" "$queue" || { rm -f "$tmp"; exit 1; }
    echo "dropped: $line"
  fi
  if [ ! -s "$queue" ] && [ -f "$idf" ]; then
    read -r id _ < "$idf"
    if [ -n "$id" ]; then orca_ automations remove "$id" >/dev/null || { echo "resume.sh: Orca did not remove the automation $id" >&2; exit 1; }; fi
    rm -f "$idf"; echo "removed the resume automation ${id:-?} (queue empty)"
  fi
  exit 0
fi

[ $# -ge 1 ] || usage; at=$1; shift
epoch=$(date -d "$at" +%s 2>/dev/null) || { echo "resume.sh: not a time: $at" >&2; exit 2; }
now=$(date +%s); [ "$epoch" -lt $((now + 60)) ] && epoch=$((now + 60))
iso=$(date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ)

acquire || exit 1
if [ $# -gt 0 ]; then
  line=$(printf '%q ' "$@"); line=${line% }
  if ! grep -qxF -e "$line" -e "$inflight$line" -- "$queue" 2>/dev/null; then
    tmp=$(mktemp "$queue.XXXXXX") || exit 1
    {
      { [ ! -f "$queue" ] || cat "$queue"; } &&
      printf '%s\n' "$line"
    } > "$tmp" && mv -f "$tmp" "$queue" || { rm -f "$tmp"; exit 1; }
  fi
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
prompt="Sigue"   # what to run is in the woken session's reload (reload.sh, "Usage limit")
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
