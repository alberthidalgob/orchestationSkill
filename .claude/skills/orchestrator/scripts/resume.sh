#!/usr/bin/env bash
# resume.sh: the automatic resume after a usage limit (references/context.md, "Resuming on its own").
#
#   resume.sh <workspace> [--provider P] <resume time, ISO> [<command>...]   queue, schedule
#   resume.sh <workspace> --run [P]                                          what the run does
#   resume.sh <workspace> [--provider P] --drop <command>...                 unqueue one command
#
# P is the agent whose limit stopped the work: claude (the default), codex or antigravity.
# Each provider has its own limit and its own reset, so each has its own queue and its own
# automation, at its own time, in state/resume/P.queue and state/resume/P.automation.
# <workspace> is the owning orchestrator's folder. A start refused by launch.sh calls it with its
# own launch.sh command; a session that hit the limit mid-work (or the super for it) calls it
# with no command, only to have the resume scheduled. A later call for the same provider adds
# its command to that queue and keeps the automation that is already there, unless that one
# is gone or set later than this call's time, then it is replaced by one at this time.
#
# The automation is one Orca run at the resume time: in the super bot's chat when
# .orchestrator.json names it ("bot": "<name>"; --once --by), otherwise a new session in the
# owner's workspace (default standard tier; a cron with the day and month, as --once is for bots only).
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
absolute_folder() { CDPATH= cd -P -- "$1" && (pwd -W 2>/dev/null || pwd); }
ws=${1//$'\r'/}; ws=${ws//\\//}; shift
[ -f "$ws/.orchestrator.json" ] || { echo "resume.sh: no .orchestrator.json in $ws" >&2; exit 1; }
ws=$(absolute_folder "$ws") || exit 1
prov=claude; run=0; drop=0
if [ "$1" = "--run" ]; then run=1; prov=${2:-claude}
elif [ "$1" = "--provider" ]; then [ $# -ge 3 ] || usage; prov=$2; shift 2; fi
if [ "$run" = 0 ] && [ "${1:-}" = "--drop" ]; then drop=1; shift; fi
case "$prov" in claude|codex|antigravity) ;; *) usage ;; esac
state="$ws/state/resume"
queue="$state/$prov.queue"
idf="$state/$prov.automation"
lock="$state/.lock"
quota="$queue.quota"
running="$queue.running"
inflight='# resume-in-flight: '
mkdir -p "$state" || exit 1
field() { printf '%s\n' "$cfg" | awk -F '\t' -v path="$1" '$1 == path && $2 == "string" { print $3 }'; }
orca_() { bash "$here/orca.sh" "$ws" "$@"; }

locked=0
migration_lock=
take_lock() { bash "$here/lock.sh" take "$1" "${ORCHESTRATOR_LOCK_TIMEOUT:-60}" --pid "$$"; }
drop_lock() { bash "$here/lock.sh" drop "$1" --pid "$$"; }
unlock() {
  if [ "$locked" = 1 ]; then drop_lock "$lock" || return 1; locked=0; fi
}
release_locks() {
  unlock
  [ -z "$migration_lock" ] || drop_lock "$migration_lock"
}
trap release_locks EXIT
trap 'exit 1' HUP INT TERM
acquire() {
  take_lock "$lock" || return 1
  locked=1
}

append_line() { # append_line <file> <line> [additional grep patterns]; hold the queue lock
  local file=$1 entry=$2 tmp
  shift 2
  if [ -e "$file" ]; then
    [ -f "$file" ] || return 1
    grep -qxF -e "$entry" "$@" -- "$file"
    case $? in 0) return 0 ;; 1) ;; *) return 1 ;; esac
  fi
  tmp=$(mktemp "$file.XXXXXX") || return 1
  {
    { [ ! -f "$file" ] || awk '{ print }' "$file"; } &&
    printf '%s\n' "$entry"
  } > "$tmp" && mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

find_super() {
  local folder=$ws parent
  while :; do
    if [ -f "$folder/.orchestrator.json" ] &&
      tr -d '\r\n' < "$folder/.orchestrator.json" | grep -q '"level" *: *"super"'; then
      printf '%s\n' "$folder"
      return 0
    fi
    parent=$(absolute_folder "$folder/..") || return 1
    [ "$parent" != "$folder" ] || return 1
    folder=$parent
  done
}

# Read a literal shell word from the migration command prefix. Legacy lines were written
# with printf %q. Also accept ordinary single- and double-quoted paths. Never run the line.
legacy_word() {
  local plain='([^[:space:]\\'"'\"\$"'`;&|<>()]|\\.)+'
  local quoted='"[^"\\'"'\$"'`]*"|'"'[^']*'"
  local ansi="\\\$'([^'\\\\]|\\\\.)*'"
  local pattern="^[[:blank:]]*($plain|$quoted|$ansi)([[:blank:]]+|$)"
  local escape='^([^\\]*)\\(.)(.*)$' token
  [[ "$rest" =~ $pattern ]] || return 1
  token=${BASH_REMATCH[1]}
  rest=${rest:${#BASH_REMATCH[0]}}
  case "$token" in
    "\$'"*) token=${token#"\$'"}; word=$(printf '%b' "${token%\'}") ;;
    \"*\"|\'*\') word=${token:1:${#token}-2} ;;
    *)
      word=
      while [[ "$token" =~ $escape ]]; do
        word+=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
        token=${BASH_REMATCH[3]}
      done
      word+=$token ;;
  esac
}

legacy_owner() {
  local rest=${1#"$inflight"} super=$2 word parent target
  legacy_word && [ "$word" = bash ] && legacy_word || return 1
  word=${word//\\//}
  case "${word##*/}" in
    launch.sh) ;;
    continuation.sh) legacy_word && [ "$word" = wake ] || return 1 ;;
    *) return 1 ;;
  esac
  legacy_word && [ -n "$word" ] || return 1
  word=${word//\\//}
  case "$word" in
    /*|[a-zA-Z]:/*) absolute_folder "$word" 2>/dev/null ;;
    *)
      # Relative owners in old launch commands were written from an ancestor of the super.
      parent=$super
      while :; do
        if target=$(absolute_folder "$parent/$word" 2>/dev/null); then
          case "$target" in "$super"|"${super%/}/"*) printf '%s\n' "$target"; return 0 ;; esac
        fi
        target=$(absolute_folder "$parent/..") || return 1
        [ "$target" != "$parent" ] || return 1
        parent=$target
      done ;;
  esac
}

migrate_line() (
  local line=$1 file=$2 super=$3 target target_state target_lock
  target=$(legacy_owner "$line" "$super") || target=$super
  target_state="$target/state/resume"
  if [ "$target" != "$ws" ] && [ "$target" != "$super" ]; then
    target_lock="$target_state/.lock"
    mkdir -p "$target_state" && take_lock "$target_lock" || return 1
    trap 'drop_lock "$target_lock"' EXIT
  fi
  append_line "$target_state/$file" "$line"
)

migrate_queue() {
  local source=$1 file=$2 super=$3 line
  [ -e "$source" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    migrate_line "${line%$'\r'}" "$file" "$super" || return 1
  done < "$source" || return 1
  rm -f -- "$source"
}

move_legacy_file() {
  local source=$1 target=$2
  [ -e "$source" ] || return 0
  [ ! -d "$target" ] && mv -f -- "$source" "$target"
}

prepare_queue() {
  local super super_state super_lock old_queue old_id suffix provider legacy_queue legacy_found=0
  local -a legacy_suffixes=('' -claude -codex -antigravity)
  super=$(find_super) || { acquire; return $?; }
  super_state="$super/state/resume"
  super_lock="$super_state/.lock"
  old_queue="$super/state/resume-queue"
  old_id="$super/state/.resume-automation"
  for suffix in "${legacy_suffixes[@]}"; do
    legacy_queue="$old_queue$suffix.sh"
    if [ -e "$legacy_queue" ] || [ -e "$legacy_queue.running" ] ||
      [ -e "$legacy_queue.quota" ] || [ -e "$old_id$suffix" ]; then
      legacy_found=1
      break
    fi
  done
  # All migrations take the super lock before a sub lock. Ordinary runs never
  # need both locks, and a sub with no legacy state leaves the super untouched.
  if [ "$legacy_found" = 1 ] && [ "$ws" != "$super" ]; then
    mkdir -p "$super_state" && take_lock "$super_lock" || return 1
    migration_lock=$super_lock
  fi
  acquire || return 1
  [ "$legacy_found" = 1 ] || return 0

  for suffix in "${legacy_suffixes[@]}"; do
    provider=${suffix#-}; provider=${provider:-claude}
    legacy_queue="$old_queue$suffix.sh"
    migrate_queue "$legacy_queue.running" "$provider.queue.running" "$super" &&
      migrate_queue "$legacy_queue" "$provider.queue" "$super" &&
      move_legacy_file "$legacy_queue.quota" "$super_state/$provider.queue.quota" &&
      move_legacy_file "$old_id$suffix" "$super_state/$provider.automation" || return 1
  done
  if [ -n "$migration_lock" ]; then
    drop_lock "$migration_lock" || return 1
    migration_lock=
  fi
}

prepare_queue || { echo "resume.sh: could not prepare the queue in $state" >&2; exit 1; }
cfg=$(awk -f "$here/json-fields.awk" "$ws/.orchestrator.json") || exit 1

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
  if [ -s "$running" ]; then
    echo "resume.sh: reconcile the interrupted legacy batch in $running before replay" >&2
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

if [ $# -gt 0 ]; then
  line=$(printf '%q ' "$@"); line=${line% }
  append_line "$queue" "$line" -e "$inflight$line" || exit 1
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
