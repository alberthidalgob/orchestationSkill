#!/usr/bin/env bash
# Directory locks with a caller-owned record. Run this script with bash.

usage() {
  printf '%s\n' 'usage: lock.sh take <dir> [timeout] [--pid P]' \
    '       lock.sh drop <dir> [--pid P] [--force]' \
    '       lock.sh owner <dir>' \
    '       lock.sh session-owner <lock.md>' \
    '       lock.sh session-drop <lock.md> <identity> <checked contents>' >&2
  exit 2
}

valid_pid() { [[ $1 =~ ^[1-9][0-9]*$ ]]; }

session_owner() {
  [ -f "$1" ] && awk '
    { sub(/\r$/, ""); sub(/^- /, "") }
    /^Identity: / {
      id = $2
      gsub(/^\140|\140$/, "", id)
      count++
    }
    END { if (count == 1 && id ~ /^(orca_session_id:|term_|ctx_)[A-Za-z0-9_.-]+$/) print id; else exit 1 }
  ' "$1"
}

# Git Bash has both MSYS and native Windows process IDs.
pid_running() {
  kill -0 "$1" 2>/dev/null && return 0
  [ "$windows" = 1 ] || return 1
  ps -W | awk -v pid="$1" '$1 == pid || $4 == pid { found = 1 } END { exit !found }'
}

read_owner() {
  owner_pid= owner_host= owner_start= owner_cmd=
  local line
  [ -s "$1" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line//$'\r'/}
    case $line in
      pid=*) owner_pid=${line#pid=} ;;
      host=*) owner_host=${line#host=} ;;
      start=*) owner_start=${line#start=} ;;
      cmd=*) owner_cmd=${line#cmd=} ;;
    esac
  done < "$1"
}

older_than_ten() {
  local modified
  modified=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1
  [ "$(( $(date +%s) - modified ))" -gt 10 ]
}

directory_id() {
  stat -c '%d:%i:%w' "$1" 2>/dev/null || stat -f '%d:%i:%B' "$1" 2>/dev/null
}

# A remover must claim its turn before renaming the directory. A dead claimant's
# slot stays in place and the next claimant uses the next slot. Reusing the old
# slot would allow two contenders to race to erase a new claim.
claim_change() {
  local claimant=$1 slot=0 previous claim
  while :; do
    claim=.change.$slot
    if (set -C; printf '%s\n' "$claimant" > "$claim") 2>/dev/null; then return 0; fi
    previous=$(cat "$claim" 2>/dev/null) || return 1
    if valid_pid "$previous"; then
      kill -0 "$previous" 2>/dev/null && return 1
    else
      older_than_ten "$claim" || return 1
    fi
    slot=$((slot + 1))
  done
}

dead_owner() {
  [ "$owner_host" = "$host" ] && valid_pid "$owner_pid" && ! pid_running "$owner_pid"
}

change_lock() (
  local action=$1 claimant=${BASHPID:-} identity stale
  # Bash 3.2 has no BASHPID, and $$ would name the parent of this subshell.
  [ -n "$claimant" ] || claimant=$(exec bash -c 'printf "%s\n" "$PPID"')
  cd -- "$dir" 2>/dev/null || return 1
  identity=$(directory_id .) || return 1
  # Check the age before creating a claim, which updates the directory mtime.
  case $action in
    publish) [ ! -s owner ] || return 1 ;;
    reclaim)
      read_owner owner
      if [ -s owner ]; then dead_owner || return 1
      else older_than_ten . || return 1
      fi ;;
    drop)
      read_owner owner
      [ "$force" = 1 ] || [ "$owner_pid" = "$pid" ] || return 1 ;;
  esac
  claim_change "$claimant" || return 1
  # A contender may have entered just before another invocation renamed the
  # directory. In Git Bash the working directory can resolve to its replacement.
  [ "$(directory_id "$dir")" = "$identity" ] || return 1
  case $action in
    publish)
      [ ! -s owner ] || return 1
      printf 'pid=%s\nhost=%s\nstart=%s\ncmd=%s\n' "$pid" "$host" "$started" "$command" > ".owner.$$" &&
        mv -f -- ".owner.$$" owner ;;
    reclaim|drop)
      read_owner owner
      if [ "$action" = reclaim ] && [ -s owner ]; then dead_owner || return 1; fi
      if [ "$action" = drop ] && [ "$force" = 0 ]; then [ "$owner_pid" = "$pid" ] || return 1; fi
      stale=$dir.stale.$$
      [ ! -e "$stale" ] && mv -- "$dir" "$stale" 2>/dev/null || return 1
      rm -rf -- "$stale" ;;
  esac
)

[ $# -ge 2 ] || usage
action=$1 dir=${2//$'\r'/} pid=$PPID timeout=60 force=0
shift 2
[ -n "$dir" ] || usage
requested_dir=$dir
case $action in
  session-owner)
    [ "$#" = 0 ] || usage
    session_owner "$dir"
    exit $? ;;
  session-drop)
    [ "$#" = 2 ] || usage
    [ ! -e "$dir" ] && exit 0
    [ "$(session_owner "$dir")" = "$1" ] && [ "$(cat -- "$dir")" = "$2" ] &&
      rm -- "$dir"
    exit $? ;;
  owner)
    [ $# = 0 ] || usage
    [ -s "$dir/owner" ] && tr -d '\r' < "$dir/owner"
    exit $? ;;
  take)
    if [[ ${1:-} =~ ^[0-9]+$ ]]; then timeout=$((10#$1)); shift; fi ;;
  drop) ;;
  *) usage ;;
esac
while [ $# -gt 0 ]; do
  case $1 in
    --pid) [ $# -ge 2 ] || usage; pid=${2//$'\r'/}; shift 2 ;;
    --force) [ "$action" = drop ] || usage; force=1; shift ;;
    *) usage ;;
  esac
done
valid_pid "$pid" || usage

parent=$(cd -- "$(dirname -- "$dir")" && pwd -P) || exit 1
dir=${parent%/}/$(basename -- "$dir")
windows=0
case $(uname -s) in MINGW*|MSYS*|CYGWIN*) windows=1 ;; esac

if [ "$action" = drop ]; then
  [ ! -d "$dir" ] || change_lock drop
  exit $?
fi

deadline=$((SECONDS + timeout))
host=$(hostname | tr -d '\r\n')
command=''
if [ -r "/proc/$pid/cmdline" ]; then
  command=$(tr '\000' ' ' 2>/dev/null < "/proc/$pid/cmdline")
  command=${command% }
fi
if [ -z "$command" ]; then
  if [ "$windows" = 1 ]; then
    command=$(ps -W | awk -v pid="$pid" '$1 == pid || $4 == pid {
      sub(/^[[:space:]]*([^[:space:]]+[[:space:]]+){7}/, ""); print; exit
    }')
  else
    command=$(ps -p "$pid" -o args= 2>/dev/null)
  fi
fi
command=$(printf '%s' "${command:-unknown}" | tr -d '\r\n')

while :; do
  if mkdir -- "$dir" 2>/dev/null; then
    started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    change_lock publish && exit 0
  elif change_lock reclaim; then
    continue
  fi
  [ "$SECONDS" -lt "$deadline" ] || break
  sleep 1
done

read_owner "$dir/owner" 2>/dev/null
printf 'lock.sh: %s held by pid %s on %s since %s: %s\n' "$requested_dir" \
  "${owner_pid:-unknown}" "${owner_host:-unknown}" "${owner_start:-unknown}" \
  "${owner_cmd:-unknown}" >&2
exit 1
