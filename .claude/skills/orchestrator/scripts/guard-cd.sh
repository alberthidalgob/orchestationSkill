#!/usr/bin/env bash
# guard-cd.sh: refuse a shell command that changes directory into another orchestrator's folder.
#
# Claude Code PreToolUse hook for Bash and PowerShell (templates/claude-settings.json; for a
# super bot, templates/bot-claude-settings.json passes its workspace as the argument). In
# Claude Code a `cd` at the start of a command persists to the next calls, and an orchestrator's
# role comes from the nearest .orchestrator.json, so a super that runs `cd subs/<name> && ...`
# would act from a sub's folder (seen in the alpha, SI-006, SI-018).
#
# It reads the hook's JSON on stdin, finds every cd / pushd / Set-Location / sl target in the
# command, and resolves it from the session's cwd. If the nearest .orchestrator.json up from a
# target is not the one of this session's folder, it exits 2 with the reason (Claude Code then
# blocks the call and shows the reason to the model). Anything else: exit 0, silently.
# Only bash, sed, grep, tr. Never blocks on its own failure.

export PATH="/usr/bin:/bin:$PATH"
input=$(timeout 3 cat 2>/dev/null || true)
[ -n "$input" ] || exit 0

jstr() { # JSON string value of a key, unescaped (\" and \\)
  printf '%s' "$input" | tr -d '\n' \
    | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\(\([^\"\\\\]\|\\\\.\)*\)\".*/\1/p" | head -1 \
    | sed 's/\\"/"/g; s/\\\\/\\/g'
}

command=$(jstr command); [ -n "$command" ] || exit 0
cwd=$(jstr cwd | tr '\\' '/'); cwd=${cwd:-$(pwd)}
# $1, optional: the workspace of a super bot, whose home folder is not an orchestrator folder.
home=$(printf '%s' "${1:-${CLAUDE_PROJECT_DIR:-$cwd}}" | tr '\\' '/')

owner() { # nearest folder with .orchestrator.json, up from $1 (empty if none)
  local d=$1
  while [ -n "$d" ] && [ "$d" != / ] && [ "$d" != . ]; do
    [ -f "$d/.orchestrator.json" ] && { (cd "$d" 2>/dev/null && pwd) || printf '%s' "$d"; return; }
    case "$d" in [A-Za-z]:|/[a-z]) return ;; esac
    d=$(dirname "$d")
  done
}
same() { [ "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$2" | tr 'A-Z' 'a-z')" ]; }

mine=$(owner "$home"); [ -n "$mine" ] || exit 0   # this session is not an orchestrator

targets=$(printf '%s\n' "$command" | tr ';&|()' '\n\n\n\n\n' \
  | sed -n -E 's/^[[:space:]]*(cd|pushd|Set-Location|sl|chdir)[[:space:]]+(-[A-Za-z]+[[:space:]]+)*//p' \
  | sed -E 's/^"([^"]*)".*/\1/; s/^'\''([^'\'']*)'\''.*/\1/; s/[[:space:]].*$//' | tr '\\' '/')

while IFS= read -r t; do
  [ -n "$t" ] || continue
  case "$t" in
    '~'*) t="$HOME${t#\~}" ;;
    /*|[A-Za-z]:*) ;;
    *) t="$cwd/$t" ;;
  esac
  [ -d "$t" ] || continue
  other=$(owner "$(cd "$t" 2>/dev/null && pwd)")
  [ -n "$other" ] || continue
  same "$other" "$mine" && continue
  echo "Refused by the orchestrator skill (guard-cd.sh): this command changes directory into $other, another orchestrator's folder. A cd persists in Claude Code and would change your role. Use absolute paths, git -C <folder> and your file tools instead (SKILL.md, \"Never change directory into another orchestrator's folder\")." >&2
  exit 2
done <<< "$targets"
exit 0
