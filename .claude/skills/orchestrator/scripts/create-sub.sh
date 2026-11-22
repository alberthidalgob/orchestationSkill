#!/usr/bin/env bash
# create-sub.sh: build a sub-orchestrator's skeleton (references/create-sub-orchestrator.md, step 2 and 4).
#
#   create-sub.sh <workspace> <sub name> <project path> [<project name>] [--no-register]
#
# Re-runnable: it writes only what is missing, never overwrites a file, and says what it did.
# Writes in <workspace>/subs/<sub name>/: .orchestrator.json (language, debug, limits and tiers
# copied from the workspace's), CONTEXT.md, AGENTS.md, CLAUDE.md, .claude/settings.json,
# .agents/hooks.json, .codex/hooks.json, .codex/config.toml, state/ reports/ memory/,
# .gitignore, .gitattributes; then git init and a commit of the skeleton, and registers the
# folder in Orca as a folder workspace named "sub · <name>" (skip with --no-register).
# The agent still confirms the project with the user first (step 1), fills CONTEXT.md's
# purpose and launches the sub (step 5). Only bash, sed, awk, git (node, if present, checks
# the JSON files parse).

export PATH="/usr/bin:/bin:$PATH"
set -u
die() { echo "create-sub.sh: $*" >&2; exit 1; }
register=1; args=()
for a in "$@"; do case "$a" in --no-register) register=0 ;; *) args+=("$a") ;; esac; done
[ ${#args[@]} -ge 3 ] || die "usage: create-sub.sh <workspace> <sub name> <project path> [<project name>] [--no-register]"
ws=${args[0]}; name=${args[1]}; proj=$(printf '%s' "${args[2]}" | tr '\\' '/'); pname=${args[3]:-$(basename "$proj")}
here=$(cd "$(dirname "$0")" && pwd); skill=$(cd "$here/.." && (pwd -W 2>/dev/null || pwd)); t="$here/../templates"
[ -f "$ws/.orchestrator.json" ] || die "no .orchestrator.json in $ws"
printf '%s' "$name" | grep -q -E '^[a-z0-9]+(-[a-z0-9]+)*$' || die "the sub's name must be kebab-case: $name"
[ -d "$proj" ] || die "project path not found: $proj"
proj=$(cd "$proj" && (pwd -W 2>/dev/null || pwd))
d="$ws/subs/$name"; mkdir -p "$d" || die "cannot create $d"
done_=""; kept=""
put() { # put <relative path>: content on stdin, written only if missing
  if [ -e "$d/$1" ]; then kept="$kept $1"; cat > /dev/null; return; fi
  mkdir -p "$(dirname "$d/$1")"; cat > "$d/$1"; done_="$done_ $1"
}

# A top-level "key": value of the workspace's JSON, with its nested braces (not a full parser:
# it counts braces and brackets outside strings).
cfg=$(tr -d '\r' < "$ws/.orchestrator.json")
block() {
  printf '%s\n' "$cfg" | awk -v k="\"$1\"" '
    BEGIN { RS = "\001" }
    { s = $0; i = index(s, k ":"); if (!i) { i = index(s, k " :") } if (!i) exit
      s = substr(s, i); j = index(s, ":"); out = substr(s, 1, j); s = substr(s, j + 1)
      sub(/^[ \t\n]*/, "", s); depth = 0; instr = 0
      for (p = 1; p <= length(s); p++) {
        c = substr(s, p, 1); out = out c
        if (instr) { if (c == "\\") { p++; out = out substr(s, p, 1) } else if (c == "\"") instr = 0; if (!instr && depth == 0) break; continue }
        if (c == "\"") { instr = 1; continue }
        if (c == "{" || c == "[") depth++
        else if (c == "}" || c == "]") { depth--; if (depth == 0) break }
        else if (depth == 0 && (c == "," || c == "\n")) { out = substr(out, 1, length(out) - 1); break }
      }
      print " " out }'
}
copied=""
for k in language debug limits tiers; do b=$(block "$k"); [ -n "$b" ] && copied="$copied,
$b"; done

put .orchestrator.json <<EOF
{
  "level": "sub",
  "name": "$name",
  "projects": [ { "name": "$pname", "path": "$proj" } ]$copied,
  "blind": "instructed",
  "review": { "phases": ["spec", "code"] },
  "tests": { "status": "pending" },
  "promotion": { "status": "pending" }
}
EOF
put CONTEXT.md <<EOF
# $name

## Purpose
What this sub manages and why it exists.

## Project
- $pname: $proj.

## Relation to other projects
Only the project's name and the agreed interface or contract.
Never handles or contact details of other subs: everything goes through the super.

## Initial task
Reference to the specification sent by the super.
EOF
put AGENTS.md < "$t/AGENTS.md"
put CLAUDE.md < "$t/CLAUDE.md"
put .claude/settings.json < "$t/claude-settings.json"
fs=$(printf '%s' "$skill" | tr '\\' '/')
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) put .agents/hooks.json < <(sed "s#<skill folder>#$fs#g" "$t/agy-hooks.json") ;;
  *) put .agents/hooks.json < <(sed "s#<skill folder>#$fs#g; s#\\\\\"C:[^\"]*bash.exe\\\\\"#bash#" "$t/agy-hooks.json") ;;
esac
put .codex/hooks.json < <(sed "s#<skill folder>#$fs#g; s# <workspace, only for a super bot>##g" "$t/codex-hooks.json")
put .codex/config.toml < "$t/codex-config.toml"
for k in state reports memory; do [ -d "$d/$k" ] || { mkdir -p "$d/$k"; : > "$d/$k/.keep"; done_="$done_ $k/"; }; done
put .gitignore < <(printf 'views/\n')
put .gitattributes < <(printf '* text=auto eol=lf\n')

if command -v node >/dev/null 2>&1; then
  for j in .orchestrator.json .claude/settings.json .agents/hooks.json .codex/hooks.json; do
    node -e 'JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))' "$d/$j" 2>/dev/null || die "$j does not parse: fix it by hand in $d"
  done
fi

if [ ! -d "$d/.git" ]; then git -C "$d" init -q || die "git init failed"; done_="$done_ git"; fi
git -C "$d" add -A >/dev/null 2>&1
if ! git -C "$d" diff --cached --quiet 2>/dev/null; then
  git -C "$d" commit -q -m "skeleton of the sub $name (created by the super)" && done_="$done_ commit"
fi

echo "Sub $name in $d"
echo "- written:${done_:- nothing}"
[ -n "$kept" ] && echo "- already there, kept:$kept"
if [ "$register" = 1 ]; then
  if command -v orca >/dev/null 2>&1; then
    wd=$(cd "$d" && (pwd -W 2>/dev/null || pwd))
    ans=$(orca repo add --path "$wd" --kind folder --json 2>&1)
    id=$(printf '%s' "$ans" | sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
    if [ -n "$id" ]; then
      orca project setup-update --setup "$id" --display-name "sub · $name" --json >/dev/null 2>&1
      echo "- Orca: registered as \"sub · $name\" ($id)"
    else
      echo "- Orca: not registered: $(printf '%s' "$ans" | tr -d '\n' | cut -c1-200)"
    fi
  else
    echo "- Orca: orca not on the PATH, not registered"
  fi
fi
echo "- Codex: the first Codex session in this folder asks the user to trust the folder and then its hooks (agent-support.md)."
echo "Next: fill CONTEXT.md's purpose, record the decision, launch the sub (create-sub-orchestrator.md, step 5)."
