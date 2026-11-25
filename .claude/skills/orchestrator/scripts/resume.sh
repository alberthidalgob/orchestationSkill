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
# The automation runs in the owner's bot chat when .orchestrator.json names a bot. For a
# terminal owner it starts in the owner's workspace and can reuse that automation's own session.
# Orca's list confirms which automations exist. Failed removals go in state/resume/P.orphans
# for retry on the next call. The prompt tells the owner to run resume.sh <workspace> --run P,
# which is also printed by reload.sh ("Usage limit"). The command removes the automation,
# reruns queued commands in order, and schedules another run if a command refuses on quota
# (exit 3 with the new time in $ORCHESTRATOR_RESUME_QUOTA, as launch.sh and continuation.sh do).
# An unconfirmed dispatch stays in the queue for explicit reconciliation.
# --drop removes a queued command that is not in flight (continuation.sh done, or a wake run by
# hand), and the automation with it when the queue is left empty.
# Prints "resume-at: <ISO time>" and "resume-automation: <id>" on success.
# When scheduling fails, it prints "reset-at: <ISO time> (not queued)" and exits 1.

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

orphans="$state/$prov.orphans"

list_automations() {
  local out fields
  if ! out=$(orca_ --full automations list --json) ||
    ! fields=$(printf '%s\n' "$out" | awk -f "$here/json-fields.awk") ||
    ! grep -qxF $'/ok\tliteral\ttrue' <<< "$fields"; then
    echo "resume.sh: could not list Orca automations" >&2
    return 1
  fi
  automations=$(printf '%s\n' "$fields" | awk -F '\t' '
    $1 ~ /^\/result\/automations\/[0-9]+\/(id|name)$/ && $2 == "string" {
      split($1, path, "/")
      if (path[5] == "id" && $3 ~ /^[[:alnum:]_][[:alnum:]_-]*$/) ids[path[4]] = $3
      if (path[5] == "name") names[path[4]] = $3
    }
    END { for (i in ids) printf "%s\t%s\n", ids[i], names[i] }
  ')
}

remove_automation() {
  local out fields
  out=$(orca_ --full automations remove "$1" --json) &&
    fields=$(printf '%s\n' "$out" | awk -f "$here/json-fields.awk") &&
    grep -qxF $'/ok\tliteral\ttrue' <<< "$fields" &&
    grep -qxF $'/result/removed\tliteral\ttrue' <<< "$fields"
}

retry_orphans() {
  [ -s "$orphans" ] || return 0
  local id tmp
  tmp=$(mktemp "$orphans.XXXXXX") || return 1
  while IFS= read -r id || [ -n "$id" ]; do
    id=${id%$'\r'}
    if [[ "$automations" == "$id"$'\t'* || "$automations" == *$'\n'"$id"$'\t'* ]]; then
      if ! remove_automation "$id" && ! printf '%s\n' "$id" >> "$tmp"; then
        rm -f -- "$tmp"
        return 1
      fi
      # This list is a snapshot. An orphan stays out of the scheduling decision even if
      # removal failed again, so it is neither kept nor removed twice in this call.
      automations=$(printf '%s\n' "$automations" | awk -F '\t' -v id="$id" '$1 != id')
    fi
  done < "$orphans"
  if [ -s "$tmp" ]; then
    mv -f -- "$tmp" "$orphans" || { rm -f -- "$tmp"; return 1; }
  else
    rm -f -- "$tmp" "$orphans"
  fi
}

create_automation_id() {
  local token previous= key= depth=0
  local -a objects
  # Tokenize JSON strings whole so a prompt or a nested object cannot supply the id.
  while IFS= read -r token; do
    case "$token" in
      '{'|'[') depth=$((depth + 1)); objects[depth]=$token$key ;;
      '}'|']') depth=$((depth - 1)) ;;
      ':') key=$previous; continue ;;
      \"*)
        if [ "$depth" = 3 ] && [ "${objects[1]}" = '{' ] &&
          [ "${objects[2]}" = '{"result"' ] && [ "${objects[3]}" = '{"automation"' ] &&
          [ "$key" = '"id"' ]; then
          printf '%s\n' "$token" | sed -nE 's/^"([[:alnum:]_][[:alnum:]_-]*)"$/\1/p'
          return
        fi ;;
    esac
    previous=$token
    key=
  done < <(printf '%s' "$1" | tr -d '\r\n' | grep -oE '"([^"\\]|\\.)*"|[][{}:,]')
}

if { [ "$run" = 1 ] || [ "$drop" = 1 ]; } && [ -s "$orphans" ]; then
  if list_automations; then retry_orphans || exit 1; fi
fi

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

epoch_of() {
  date -d "$1" +%s 2>/dev/null ||
    date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null
}

date_at() {
  local seconds=$1
  shift
  date -d "@$seconds" "$@" 2>/dev/null || date -r "$seconds" "$@"
}

[ $# -ge 1 ] || usage; at=$1; shift
epoch=$(epoch_of "$at") || { echo "resume.sh: not a time: $at" >&2; exit 2; }
now=$(date +%s); [ "$epoch" -lt $((now + 60)) ] && epoch=$((now + 60))
iso=$(date_at "$epoch" -u +%Y-%m-%dT%H:%M:%SZ) || exit 1

if [ $# -gt 0 ]; then
  line=$(printf '%q ' "$@"); line=${line% }
  append_line "$queue" "$line" -e "$inflight$line" || exit 1
fi

schedule_failed() { echo "reset-at: $iso (not queued)"; exit 1; }
list_automations && retry_orphans || schedule_failed

name="orchestrator-resume ${ws##*/} $prov"
saved_id= old= kept= candidates=()
if [ -f "$idf" ]; then
  read -r saved_id old < "$idf"
  saved_id=${saved_id%$'\r'}
  old=${old%$'\r'}
fi
# Only the local receipt gives us a confirmed time. Treat a matching name without that
# receipt as later and replace it, since keeping it could miss the requested wake.
while IFS=$'\t' read -r id listed_name; do
  [ -n "$id" ] || continue
  [ "$id" = "$saved_id" ] || [ "$listed_name" = "$name" ] || continue
  candidates+=("$id")
  if [ "$id" = "$saved_id" ] && [ -n "$old" ] &&
    old_epoch=$(epoch_of "$old") && [ "$old_epoch" -le "$epoch" ]; then
    kept=$id
  fi
done <<< "$automations"

if [ -z "$kept" ]; then
  skill=$(cd "$here/.." && pwd) || schedule_failed
  prompt="Continue where you left off. Usage-limit queue due: run bash \"$skill/scripts/resume.sh\" \"$ws\" --run $prov."
  bot=$(field /bot)
  if [ -n "$bot" ]; then
    destination=(--bot "$bot" --runs-in chat --once --by "$iso")
  else
    role=super
    [ "$(field /level)" != sub ] || role=sub
    agent=$(field "/agents/$role/agent")
    [ -n "$agent" ] || agent=$(field /agents/default/agent)
    tier=$(field "/agents/$role/tier")
    super_cfg=
    if super=$(find_super) && [ "$super" != "$ws" ]; then
      super_cfg=$(awk -f "$here/json-fields.awk" "$super/.orchestrator.json") || super_cfg=
      [ -n "$agent" ] || agent=$(cfg=$super_cfg field "/agents/$role/agent")
      [ -n "$agent" ] || agent=$(cfg=$super_cfg field /agents/default/agent)
      [ -n "$tier" ] || tier=$(cfg=$super_cfg field "/agents/$role/tier")
    fi
    agent=${agent:-claude}
    tier=${tier:-standard}
    model=$(field "/tiers/$agent/$tier/model")
    effort=$(field "/tiers/$agent/$tier/effort")
    if [ -z "$model" ] && [ -n "$super_cfg" ]; then
      model=$(cfg=$super_cfg field "/tiers/$agent/$tier/model")
      effort=$(cfg=$super_cfg field "/tiers/$agent/$tier/effort")
    fi
    if ! [[ "$model" =~ ^[[:alnum:]_./:+-]+$ && "$effort" =~ ^[[:alnum:]_-]*$ ]]; then
      echo "resume.sh: set a valid model and optional effort at tiers.$agent.$tier" >&2
      schedule_failed
    fi
    agent_args="--model $model"
    [ -z "$effort" ] || agent_args+=" --effort $effort"
    # --once is for bots only. The date in the cron limits it to one run each year,
    # and --run removes the automation.
    cron=$(date_at "$epoch" +'%M %H %d %m *' | sed -E 's/(^| )0([0-9])/\1\2/g')
    [ -n "$cron" ] || schedule_failed
    destination=(--provider "$agent" --workspace "path:$ws" --workspace-mode existing --reuse-session
      --trigger "$cron" "--extra-agent-args=$agent_args")
  fi
fi

for id in "${candidates[@]}"; do
  [ "$id" = "$kept" ] && continue
  remove_automation "$id" || append_line "$orphans" "$id" || schedule_failed
done
if [ -n "$kept" ]; then
  echo "resume-at: $old"
  echo "resume-automation: $kept (kept)"
  exit 0
fi
rm -f -- "$idf" || schedule_failed

# Orca chooses the precheck shell, which may lack Git Bash. A skipped cron run would not
# recur for a year. --run checks the quota itself and rearms on exit 3.
if out=$(orca_ --full automations create --name "$name" "${destination[@]}" --prompt "$prompt" --json); then
  id=$(create_automation_id "$out")
else
  id=
fi
if [ -z "$id" ]; then
  echo "resume.sh: Orca did not create the automation: $out" >&2
  schedule_failed
fi
tmp=$(mktemp "$idf.XXXXXX") || schedule_failed
if ! { printf '%s %s\n' "$id" "$iso" > "$tmp" && mv -f -- "$tmp" "$idf"; }; then
  rm -f -- "$tmp"
  schedule_failed
fi
echo "resume-at: $iso"
echo "resume-automation: $id"
exit 0
