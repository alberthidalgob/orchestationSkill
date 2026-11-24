#!/usr/bin/env bash
# Claude Code PreToolUse hook for Bash and PowerShell. A directory change may persist
# into the next call, and the nearest .orchestrator.json determines the session's role.
# Refuses leaving the session's orchestrator folder, entering another orchestrator's
# folder, or entering the skill folder. Bare cd and cd within the same orchestrator
# folder are allowed. Exit 2 blocks the call. Never blocks on its own failure.
# The bot hook can pass its orchestrator workspace as the first argument.

# Shared with guard-records.sh. Discard the input on timeout and use Bash's timed
# read on systems without the timeout command.
read_hook_input() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 3 cat 2>/dev/null
  else
    local payload= status=0
    IFS= read -r -d '' -t 3 payload || status=$?
    [ "$status" -le 1 ] || return 1
    printf '%s' "$payload"
  fi
}

# Shared with guard-records.sh. Decode one JSON escape at a time so a literal \n or
# a Windows backslash cannot turn into a command separator during decoding.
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
      if (first_doc <= last_doc) {
        if (strip_tabs[first_doc]) sub(/^\t+/, "")
        if ($0 == delimiter[first_doc]) first_doc++
        next
      }
      continued = 0
      for (i = 1; i <= length($0); i++) {
        c = substr($0, i, 1)
        next_char = substr($0, i + 1, 1)
        if (next_char == "" && quote != single &&
            ((powershell && c == backtick) || (!powershell && c == "\\"))) {
          continued = 1
          break
        } else if ((powershell && c == backtick && quote != single) ||
            (!powershell && c == "\\" && quote == "\"" && next_char == "\"") ||
            (!powershell && c == "\\" && quote == "" && next_char ~ /[ \t;&|()<>\"\047#]/)) {
          started = 1
          value = value next_char
          i++
        } else if (quote != "") {
          if (c != quote) value = value c
          else if (powershell && next_char == quote) {
            value = value c
            i++
          } else quote = ""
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
      if (continued) next
      if (quote != "") value = value "\n"
      else boundary()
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

check_cd() {
  local target resolved other
  while [ "$#" -gt 0 ]; do
    case "$1" in '{'|if|then|do|builtin) shift ;; *) break ;; esac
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
  local input command cwd mine home_dir skill installed_skill powershell=0
  input=$(read_hook_input) || return 0
  [ -n "$input" ] || return 0
  command=$(jstr command); [ -n "$command" ] || return 0
  cwd=$(jstr cwd); cwd=${cwd//\\//}
  cwd=${cwd:-$(pwd)}
  home_dir=${1:-${CLAUDE_PROJECT_DIR:-$cwd}}
  mine=$(owner "$(physical_dir "${home_dir//\\//}")")

  skill=$(physical_dir "$(dirname -- "${BASH_SOURCE[0]}")/..")
  installed_skill="${HOME//\\//}/.claude/skills/orchestrator"
  [ "$(jstr tool_name)" != PowerShell ] || powershell=1
  if [[ $OSTYPE == msys* || $OSTYPE == cygwin* ]]; then shopt -s nocasematch; fi

  scan_shell "$command" "$powershell" check_cd
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  export PATH="/usr/bin:/bin:$PATH"
  guard_cd "$@"
fi
