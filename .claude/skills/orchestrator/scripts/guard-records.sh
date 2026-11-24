#!/usr/bin/env bash
# Claude Code PreToolUse hook. record.sh formats and commits orchestrator records.
# In an orchestrator folder, guards reports/debug.log, reports/decisions.md,
# reports/tasks/<task>/decisions.md, reports/index.md, reports/sessions-log.md,
# state/sessions.md, state/tasks.md, state/pending-records, and the files directly
# under state/pending-records.d/. Write may create a missing file.
# A shell segment that invokes record.sh or orca.sh is exempt. Other segments are
# checked independently. Exit 2 blocks the call. Never blocks on its own failure.

export PATH="/usr/bin:/bin:$PATH"
source "$(dirname -- "${BASH_SOURCE[0]}")/guard-cd.sh" || exit 0
input=$(read_hook_input) || exit 0
[ -n "$input" ] || exit 0
shopt -s nocasematch

rec='(^|/)(reports/(debug\.log|decisions\.md|tasks/[^/]+/decisions\.md|index\.md|sessions-log\.md)|state/((sessions|tasks)\.md|pending-records(\.d/[^/]+)?))$'

use() {
  case "$1" in
    *debug.log) echo 'record.sh debug <folder> "<command>" "<answer fields>" (or run the Orca command through orca.sh)' ;;
    *decisions.md) echo 'record.sh decision <folder> <task ID> "<title>" "<decided by>" <yes|no>, with the body on stdin' ;;
    *index.md|*tasks.md) echo 'record.sh task <folder> <task ID> "<status>" ["<title>" "<projects>"]' ;;
    *sessions-log.md|*sessions.md) echo 'record.sh session open|set|close <folder> ...' ;;
    *pending-records*) echo 'record.sh --queue <debug|decision|task|session> ... to queue one, record.sh flush <folder> to write them' ;;
  esac
}

refuse() {
  echo "Refused by the orchestrator skill (guard-records.sh): $1 is a record and is written by record.sh, in one call that also commits it. Use: bash <skill folder>/scripts/$(use "$1"). See the head of scripts/record.sh and references/reports.md, \"Records\"." >&2
  exit 2
}

owned() {
  # A record can be new. Resolve its nearest existing parent before checking
  # for a marker, so paths through .. or a symlink use the actual ancestry.
  local d
  d=$(dirname -- "$1") || return 1
  while [ ! -d "$d" ]; do
    case "$d" in */*) d=${d%/*} ;; *) return 1 ;; esac
  done
  d=$(physical_dir "$d") || return 1
  [ -n "$(owner "$d")" ]
}

absolute_path() {
  local path=${1//\\//}
  case "$path" in
    /*|[A-Za-z]:*) printf '%s\n' "$path" ;;
    *) printf '%s/%s\n' "$cwd" "$path" ;;
  esac
}

check_target() {
  local path
  [ -n "$1" ] || return 0
  path=$(absolute_path "$1")
  if [[ $path =~ $rec ]] && owned "$path"; then refuse "${BASH_REMATCH[2]}"; fi
}

check_copy() {
  local destination=
  local operands=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -Destination)
        destination=${2:-}
        [ "$#" -gt 1 ] && shift
        ;;
      -Destination:*) destination=${1#*:} ;;
      -*) ;;
      *) operands+=("$1") ;;
    esac
    shift
  done
  # The source can be a record. Only the destination gets written.
  if [ -z "$destination" ] && [ "${#operands[@]}" -ge 2 ]; then
    destination=${operands[${#operands[@]}-1]}
  fi
  check_target "$destination"
}

check_content_path() {
  local named= positional=
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -Path|-LiteralPath|-FilePath)
        check_target "${2:-}"
        named=1
        [ "$#" -gt 1 ] && shift
        ;;
      -Path:*|-LiteralPath:*|-FilePath:*)
        check_target "${1#*:}"
        named=1
        ;;
      -Value|-InputObject|-Encoding|-Width|-Stream)
        [ "$#" -gt 1 ] && shift
        ;;
      -*) ;;
      *) [ -n "$positional" ] || positional=$1 ;;
    esac
    shift
  done
  [ -n "$named" ] || check_target "$positional"
}

check_segment() {
  local command arg script_token shell_options=1
  while [ "$#" -gt 0 ]; do
    case "$1" in '{'|if|then|do|command|builtin) shift ;; *) break ;; esac
  done
  script_token=${1:-}
  script_token=${script_token//\\//}
  command=${script_token##*/}
  command=${command%.exe}
  case "$command" in
    bash|sh)
      for script_token in "${@:2}"; do
        if [ -n "$shell_options" ]; then
          if [[ $script_token =~ ^-[a-zA-Z]*c ]]; then
            script_token= # bash -c runs a command string
            break
          fi
          case "$script_token" in
            --) shell_options=; continue ;;
            -*) continue ;;
          esac
        fi
        break
      done
      ;;
  esac
  case "${script_token//\\//}" in record.sh|*/record.sh|orca.sh|*/orca.sh) return 0 ;; esac

  for arg in "${redirects[@]}"; do check_target "$arg"; done
  [ "$#" -gt 1 ] || return 0
  shift
  case "$command" in
    cp|Copy-Item) check_copy "$@" ;;
    sed|perl)
      for arg in "$@"; do
        if [[ $arg == --in-place || $arg == --in-place=* || $arg =~ ^-[a-zA-Z]*i ]]; then
          for arg in "$@"; do check_target "$arg"; done
          break
        fi
        [[ $arg == -* ]] || break
      done
      ;;
    Out-File|Set-Content|Add-Content|Clear-Content|ac|sc) check_content_path "$@" ;;
    mv|rm|tee|Remove-Item|Move-Item)
      for arg in "$@"; do
        case "$arg" in
          -Path:*|-LiteralPath:*|-FilePath:*|-Destination:*) check_target "${arg#*:}" ;;
          -*) ;;
          *) check_target "$arg" ;;
        esac
      done
      ;;
  esac
}

tool=$(jstr tool_name)
cwd=$(jstr cwd); cwd=${cwd//\\//}
cwd=${cwd:-$(pwd)}

case "$tool" in
  Edit|Write|MultiEdit)
    p=$(jstr file_path); [ -n "$p" ] || exit 0
    p=$(absolute_path "$p")
    [[ $p =~ $rec ]] || exit 0
    owned "$p" || exit 0
    [ "$tool" = Write ] && [ ! -e "$p" ] && exit 0
    refuse "${BASH_REMATCH[2]}"
    ;;
  apply_patch)
    while IFS= read -r p; do
      p=$(absolute_path "$p")
      if [[ $p =~ $rec ]] && owned "$p"; then refuse "${BASH_REMATCH[2]}"; fi
    done < <({ jstr command; jstr input; jstr patch; } | tr -d '\r' |
      sed -n -E 's/^\*\*\* (Update|Delete) File: *//p; s/^\*\*\* Move to: *//p')
    ;;
  Bash|PowerShell|exec|shell|shell_command|local_shell)
    c=$(jstr command); [ -n "$c" ] || exit 0
    powershell=0
    [ "$tool" != PowerShell ] || powershell=1
    scan_shell "$c" "$powershell" check_segment
    ;;
esac
exit 0
