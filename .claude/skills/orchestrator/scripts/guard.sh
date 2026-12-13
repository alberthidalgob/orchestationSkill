#!/usr/bin/env bash
# PreToolUse hook: guard.sh [<workspace>]. Exit 2 blocks the tool.
# The raw input screen skips JSON decoding, shell tokenization and filesystem
# checks when there is no possible directory change, protected record path or Orca call.
# It also looks through shell quotes and continuations that can split trigger
# words. A possible match always goes through the checks. Input errors fail open.

# The tool sends JSON and closes stdin. Read to EOF with Bash's timeout so the
# common path needs no subprocess even when timeout and cat are installed.
read_hook_input() {
  local status=0
  IFS= read -r -d '' -t 3 input || status=$?
  [ "$status" -le 1 ]
}

has_trigger() {
  case "$1" in
    *cd*|*pushd*|*chdir*|*Set-Location*|*sl[[:space:]]*|*'sl\'*|*Push-Location*|\
    *reports/*|*'reports\'*|*state/*|*'state\'*|*debug.log*|*decisions.md*|\
    *sessions*|*tasks.md*|*index.md*|*pending-records*|*orca*) return 0 ;;
    *) return 1 ;;
  esac
}

might_need_guard() {
  has_trigger "$1" && return 0
  local joined=$1
  # The shell tokenizer can join adjacent quoted text and continued lines.
  # Strip those spellings from a copy of the raw JSON for a second look.
  case "$joined" in
    *"'"*|*'\"'*|*'`'*|*'\\\n'*|*'\\\r\n'*|*$'\r'*|*$'\n'*) ;;
    *) return 1 ;;
  esac
  joined=${joined//'\\\r\n'/}
  joined=${joined//'\\\n'/}
  joined=${joined//'`\r\n'/}
  joined=${joined//'`\n'/}
  joined=${joined//'`'/}
  joined=${joined//'\"'/}
  joined=${joined//"'"/}
  joined=${joined//$'\r'/}
  joined=${joined//$'\n'/}
  has_trigger "$joined"
}

# Decode one JSON escape at a time so a literal \n or a Windows backslash cannot
# turn into a command separator during decoding.
jstr() {
  printf '%s' "$input" | tr -d '\r\n' |
    sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\(\([^\"\\\\]\|\\\\.\)*\)\".*/\1/p" |
    awk '{
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        if (c == "\\") {
          c = substr($0, ++i, 1)
          if (c == "n") c = "\n"
          else if (c == "r") c = "\r"
          else if (c == "t") c = "\t"
          else if (c != "\"" && c != "\\" && c != "/") c = "\\" c
        }
        printf "%s", c
      }
      print ""
    }'
}

# Emit words, redirects and segment boundaries. NUL framing preserves whitespace
# inside quotes. Backslashes in Windows paths remain intact for path normalization.
shell_tokens() {
  printf '%s' "$1" | awk -v powershell="$2" '
    function word() {
      if (started) {
        if (heredoc) {
          delimiter[++last_doc] = value
          strip_tabs[last_doc] = heredoc == 2
          heredoc = 0
        }
        printf "word:%s%c", value, 0
      }
      started = 0
      value = ""
    }
    function boundary() {
      word()
      printf "end%c", 0
    }
    {
      sub(/\r$/, "")
      if (reading_docs) {
        if (strip_tabs[first_doc]) sub(/^\t+/, "")
        if ($0 == delimiter[first_doc]) reading_docs = ++first_doc <= last_doc
        next
      }
      if (here_string != "") {
        if (substr($0, 1, 2) != here_string "@") next
        $0 = substr($0, 3)
        here_string = ""
      }
      continued = 0
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        next_char = substr($0, i + 1, 1)
        if (next_char == "" && quote != single &&
            ((powershell && c == backtick) || (!powershell && c == "\\"))) {
          continued = 1
          break
        } else if (ansi_quote && c == "\\" && next_char != "") {
          value = value next_char
          i++
        } else if ((powershell && c == backtick && quote != single) ||
            (!powershell && c == "\\" && quote == "\"" && next_char == "\"") ||
            (!powershell && c == "\\" && quote == "" &&
              (next_char ~ /[ \t;&|()<>"\047#]/ || (heredoc && next_char != "")))) {
          started = 1
          value = value next_char
          i++
        } else if (quote != "") {
          if (c != quote) value = value c
          else if (powershell && next_char == quote) {
            value = value c
            i++
          } else {
            quote = ""
            ansi_quote = 0
          }
        } else if (!powershell && c == "$" && next_char == single) {
          started = 1
          quote = single
          ansi_quote = 1
          i++
        } else if (powershell && c == "@" && (next_char == single || next_char == "\"") &&
            substr($0, i + 2) ~ /^[ \t]*$/) {
          started = 1
          value = value c next_char
          here_string = next_char
          break
        } else if (c == "\"" || c == single) {
          started = 1
          quote = c
        } else if (c == "#" && !started) {
          break
        } else if (c ~ /[;|&()\r]/ && !(c == "&" && next_char == ">")) {
          boundary()
        } else if (c ~ /[ \t]/) {
          word()
        } else if (c == ">" || (c == "&" && next_char == ">")) {
          # Ignore descriptor duplication (e.g. 2>&1), and strip the descriptor
          # prefix from file redirects (e.g. 2>error.log).
          if (value ~ /^[0-9]+$/) started = 0
          word()
          if (c == "&") i++
          c = substr($0, i + 1, 1)
          if (c == ">") i++
          else if (c == "&") {
            i++
            while (substr($0, i + 1, 1) ~ /[0-9-]/) i++
            continue
          }
          printf "redirect%c", 0
        } else if (c == "<") {
          if (value ~ /^[0-9]+$/) started = 0
          word()
          if (next_char == "<") {
            i++
            c = substr($0, i + 1, 1)
            if (c == "<") i++
            else {
              if (c == "-") i++
              heredoc = (c == "-") ? 2 : 1
            }
          }
          printf "input%c", 0
        } else {
          started = 1
          value = value c
        }
      }
      if (continued || here_string != "") next
      if (quote != "") value = value "\n"
      else {
        boundary()
        reading_docs = first_doc <= last_doc
      }
    }
    BEGIN {
      single = sprintf("%c", 39)
      backtick = sprintf("%c", 96)
      first_doc = 1
    }
  '
}

scan_shell() {
  local token redirect=
  local words=() redirects=()
  while IFS= read -r -d '' token; do
    case "$token" in
      end) "$3" "${words[@]}"; words=() redirects=() redirect= ;;
      redirect|input) redirect=$token ;;
      word:*)
        case "$redirect" in
          redirect) redirects+=("${token#word:}") ;;
          input) ;;
          *) words+=("${token#word:}") ;;
        esac
        redirect=
        ;;
    esac
  done < <(shell_tokens "$1" "$2")
}

physical_dir() { (cd -P -- "$1" 2>/dev/null && pwd -P); }

owner() { # nearest folder with .orchestrator.json, up from a physical path
  local d=$1
  while [ -n "$d" ] && [ "$d" != / ]; do
    if [ -f "$d/.orchestrator.json" ]; then printf '%s\n' "$d"; return; fi
    d=${d%/*}
  done
}

# A directory change may persist into the next call and change the session's role.
check_cd() {
  local target resolved other
  while [ "$#" -gt 0 ]; do
    case "$1" in
      '{'|'!'|if|then|elif|else|while|until|do|builtin) shift ;;
      command)
        shift
        # command -v and -V look up a name without running it.
        [ "${1:-}" != -p ] || shift
        [ "${1:-}" != -- ] || shift
        ;;
      *) break ;;
    esac
  done
  case "${1:-}" in
    cd|pushd|[Cc][Hh][Dd][Ii][Rr]|[Ss][Ee][Tt]-[Ll][Oo][Cc][Aa][Tt][Ii][Oo][Nn]|[Ss][Ll]|\
      [Pp][Uu][Ss][Hh]-[Ll][Oo][Cc][Aa][Tt][Ii][Oo][Nn]) shift ;;
    *) return ;;
  esac
  while [[ ${1:-} =~ ^-[a-zA-Z]+$ ]]; do shift; done
  if [ "${1:-}" = -- ]; then shift; fi
  target=${1:-}
  case "$target" in
    -[Pp][Aa][Tt][Hh]:*|-[Ll][Ii][Tt][Ee][Rr][Aa][Ll][Pp][Aa][Tt][Hh]:*) target=${target#*:} ;;
  esac
  [ -n "$target" ] || return 0
  target=${target//\\//}
  case "$target" in
    '~'|'~/'*) target="$HOME${target#\~}" ;;
    /*|[A-Za-z]:*) ;;
    *) target="$cwd/$target" ;;
  esac

  # Check the conventional install location even when it is absent.
  case "${target%/}" in
    "$installed_skill"|"$installed_skill"/*) other=$installed_skill ;;
    *)
      resolved=$(physical_dir "$target") || return 0
      case "$resolved" in
        "$skill"|"$skill"/*|"$installed_skill"|"$installed_skill"/*) other=$resolved ;;
        *)
          [ -n "$mine" ] || return 0
          other=$(owner "$resolved")
          [ "$other" != "$mine" ] || return 0
          other=$resolved
          ;;
      esac
      ;;
  esac
  printf 'Refused by the orchestrator skill (guard-cd.sh): changing directory to %s would leave your orchestrator folder or enter a different role. Use absolute paths, git -C <folder> and your file tools instead.\n' "$other" >&2
  exit 2
}

guard_cd() {
  local mine home_dir skill installed_skill powershell=0
  [ -n "$command" ] || return 0
  home_dir=${1:-${CLAUDE_PROJECT_DIR:-$cwd}}
  mine=$(owner "$(physical_dir "${home_dir//\\//}")")

  skill=$(physical_dir "$(dirname -- "${BASH_SOURCE[0]}")/..")
  installed_skill="${HOME//\\//}/.claude/skills/orchestrator"
  [ "$tool" != PowerShell ] || powershell=1
  if [[ $powershell == 1 || $OSTYPE == msys* || $OSTYPE == cygwin* ]]; then shopt -s nocasematch; fi

  scan_shell "$command" "$powershell" check_cd
}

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

check_orca() {
  local executable workspace skill arg
  [ "$powershell" = 0 ] || return 0
  while [[ ${1:-} =~ ^[a-zA-Z_][a-zA-Z_0-9]*= || ${1:-} == '!' ]]; do shift; done
  executable=${1:-}
  executable=${executable//\\//}
  case "${executable##*/}" in orca|orca.exe) ;; *) return 0 ;; esac
  shift
  for arg in "$@"; do
    case "$arg" in --help) return 0 ;; --) break ;; esac
  done

  workspace=$(owner "$(physical_dir "$cwd")")
  if [ -z "$workspace" ] && [ "$guard_home" != "$cwd" ]; then
    workspace=$(owner "$(physical_dir "${guard_home//\\//}")")
  fi
  [ -n "$workspace" ] && grep -Eq '"debug"[[:space:]]*:[[:space:]]*true' "$workspace/.orchestrator.json" || return 0

  skill=$(physical_dir "$(dirname -- "${BASH_SOURCE[0]}")/..")
  printf 'Refused by the orchestrator skill (guard.sh): debug mode logs Orca calls. Run: bash %q %q' \
    "$skill/scripts/orca.sh" "$workspace" >&2
  if [ "$#" -gt 0 ]; then printf ' %q' "$@" >&2; fi
  printf '\n' >&2
  exit 2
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
  check_orca "$@"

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

# Records are formatted and committed by record.sh. Write may create a missing
# file, and a segment invoking record.sh or orca.sh is exempt.
guard_records() {
  local p powershell=0 guard_home=${1:-${CLAUDE_PROJECT_DIR:-$cwd}}
  case "$tool" in
    Edit|Write|MultiEdit)
      p=$(jstr file_path); [ -n "$p" ] || return 0
      p=$(absolute_path "$p")
      [[ $p =~ $rec ]] || return 0
      owned "$p" || return 0
      [ "$tool" = Write ] && [ ! -e "$p" ] && return 0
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
      [ -n "$command" ] || return 0
      [ "$tool" != PowerShell ] || powershell=1
      scan_shell "$command" "$powershell" check_segment
      ;;
  esac
}

guard() {
  local input= tool cwd command= shell=0 only=
  if [ "${1:-}" = --only ]; then
    case "${2:-}" in cd|records) only=$2 ;; *) return 0 ;; esac
    shift 2
  fi

  read_hook_input || return 0
  input=${input%$'\n'}
  input=${input%$'\r'}
  shopt -s nocasematch
  # Screen only tool_input: the ids and paths around it (session_id, transcript_path,
  # tool_use_id) often hold "cd" and would send most calls down the slow path.
  local screen=$input
  case "$screen" in *'"tool_input"'*) screen=${screen#*'"tool_input"'} ;; esac
  case "$screen" in *'"tool_use_id"'*) screen=${screen%'"tool_use_id"'*} ;; esac
  might_need_guard "$screen" || return 0

  export PATH="/usr/bin:/bin:$PATH"
  tool=$(jstr tool_name)
  cwd=$(jstr cwd); cwd=${cwd//\\//}
  cwd=${cwd:-$PWD}
  case "$tool" in
    Bash|PowerShell|exec|shell|shell_command|local_shell) shell=1 ;;
  esac
  if [ "$only" = cd ] || [ "$shell" = 1 ]; then
    command=$(jstr command)
    if [ "$only" != records ]; then
      shopt -u nocasematch
      guard_cd "$@"
      shopt -s nocasematch
    fi
  fi
  [ "$only" = cd ] || guard_records "$@"
  return 0
}

guard "$@"
