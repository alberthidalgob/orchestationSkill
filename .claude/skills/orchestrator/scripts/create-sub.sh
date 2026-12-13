#!/usr/bin/env bash
# create-sub.sh: build a sub-orchestrator's skeleton (references/create-sub-orchestrator.md, step 2 and 4).
#
#   create-sub.sh <workspace> <sub name> <project path> [<project name>]
#     [--icon <png path|auto> | --no-icon] [--no-register]
#
# Re-runnable: it writes only what is missing, never overwrites a file, and says what it did.
# Writes in <workspace>/subs/<sub name>/: .orchestrator.json (language, debug, limits, tiers, agents, review and short_path
# copied from the workspace's), CONTEXT.md, AGENTS.md, CLAUDE.md, .claude/settings.json,
# .agents/hooks.json, .codex/hooks.json, .codex/config.toml, state/ reports/ memory/,
# .gitignore, .gitattributes and the chosen icon.png; then git init and a commit of the skeleton, and registers the
# folder in Orca as a folder workspace named "sub · <name>" (skip with --no-register).
# The agent still confirms the project with the user first (step 1), fills CONTEXT.md's
# purpose and launches the sub (step 5). Only bash, sed, awk, git (node, if present, checks
# the JSON files parse).

export PATH="/usr/bin:/bin:$PATH"
set -u
die() { echo "create-sub.sh: $*" >&2; exit 1; }
register=1; icon=""; no_icon=0; args=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-register) register=0 ;;
    --no-icon) no_icon=1 ;;
    --icon)
      shift
      [ -n "${1:-}" ] && [ -z "$icon" ] || die "--icon needs one PNG path or auto"
      icon=$1
      ;;
    *) args+=("$1") ;;
  esac
  shift
done
[ ${#args[@]} -ge 3 ] && [ ${#args[@]} -le 4 ] || die "usage: create-sub.sh <workspace> <sub name> <project path> [<project name>] [--icon <png path|auto> | --no-icon] [--no-register]"
[ -z "$icon" ] || [ "$no_icon" = 0 ] || die "choose either --icon or --no-icon"
ws=${args[0]}; name=${args[1]}; proj=$(printf '%s' "${args[2]}" | tr '\\' '/'); pname=${args[3]:-$(basename "$proj")}
here=$(cd "$(dirname "$0")" && pwd); t="$here/../templates"
[ -f "$ws/.orchestrator.json" ] || die "no .orchestrator.json in $ws"
printf '%s' "$name" | grep -q -E '^[a-z0-9]+(-[a-z0-9]+)*$' || die "the sub's name must be kebab-case: $name"
[ -d "$proj" ] || die "project path not found: $proj"
proj=$(cd "$proj" && (pwd -W 2>/dev/null || pwd))
d="$ws/subs/$name"
if [ "$register" = 1 ] && [ -z "$icon" ] && [ "$no_icon" = 0 ] && [ ! -f "$d/icon.png" ]; then
  die "choose --icon <png path|auto> or explicitly pass --no-icon before registration"
fi
valid_icon() {
  [ -f "$1" ] && [ "$(wc -c < "$1")" -le 262144 ] &&
    [ "$(od -An -tx1 -N8 < "$1" | tr -d ' \n')" = 89504e470d0a1a0a ]
}
icon_pending=
if [ "$icon" = auto ]; then
  icon=
  if [ -e "$d/icon.png" ] || [ -L "$d/icon.png" ]; then
    :
  elif ! command -v node >/dev/null 2>&1; then
    icon_pending='automatic selection needs Node.js on PATH'
  elif icon=$(node "$t/gallery/pick-icon.mjs" -- "$name" "$pname" 2>/dev/null); then
    icon=${icon//$'\r'/}
    case "$OSTYPE" in msys*|cygwin*) icon=${icon//\\//} ;; esac
    if valid_icon "$icon"; then
      printf -- '- Automatic icon: %s\n' "$icon"
    else
      icon_pending='automatic picker returned an invalid PNG'
    fi
  else
    icon_pending='automatic icon picker failed'
  fi
  if [ -n "$icon_pending" ]; then
    icon=
    echo "- Icon selection pending: $icon_pending." >&2
  fi
elif [ -n "$icon" ] && ! valid_icon "$icon"; then
  die "--icon must be a PNG of at most 256 KiB"
fi
mkdir -p "$d" || die "cannot create $d"
done_=""; kept=""; created=()
put() { # put <relative path>: content on stdin, written only if missing
  if [ -e "$d/$1" ] || [ -L "$d/$1" ]; then kept="$kept $1"; cat > /dev/null; return; fi
  mkdir -p "$(dirname "$d/$1")" && (set -C; cat > "$d/$1") || die "cannot write $d/$1"
  created+=("$1")
  done_="$done_ $1"
}

config_blocks() {
  # Copy entire top-level members, preserving nested values and quoted delimiters.
  awk '
    { sub(/\r$/, ""); json = json $0 "\n" }
    END {
      for (i = 1; i <= length(json); i++) {
        c = substr(json, i, 1)
        if (quoted) {
          if (c == "\\") i++
          else if (c == "\"") quoted = 0
          continue
        }
        if (depth == 1 && (c == "," || c == "}")) {
          member = substr(json, start, i - start)
          sub(/^[ \t\n]+/, "", member)
          sub(/[ \t\n]+$/, "", member)
          if (member ~ /^"review"[ \t\n]*:/) review = member
          else if (member ~ /^"short_path"[ \t\n]*:/) short_path = member
          else if (member ~ /^"(language|debug|limits|tiers|agents)"[ \t\n]*:/) {
            inherited = inherited ",\n  " member
          }
          start = i + 1
        }
        if (c == "\"") quoted = 1
        else if (c == "{" || c == "[") {
          depth++
          if (depth == 1) start = i + 1
        } else if (c == "}" || c == "]") depth--
      }
      if (!review) review = "\"review\": { \"phases\": [\"spec\", \"code\"] }"
      if (!short_path) short_path = "\"short_path\": true"
      # review.sh reads the first review object, which must precede agents.review.
      printf ",\n  %s,\n  %s%s", review, short_path, inherited
    }' "$ws/.orchestrator.json"
}
json_fields() { awk -f "$here/json-fields.awk"; }
orca_field() {
  printf '%s\n' "$fields" | awk -F '\t' -v key="$1" -v type="$2" '$1 == key && $2 == type { print $3 }'
}
copied=$(config_blocks) || die "cannot read workspace config"

put .orchestrator.json <<EOF
{
  "level": "sub",
  "name": "$name",
  "projects": [ { "name": "$pname", "path": "$proj" } ]$copied,
  "blind": "instructed",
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
put_hook() {
  local template=$1 target=$2 rendered
  if [ -e "$d/$target" ] || [ -L "$d/$target" ]; then
    put "$target" < /dev/null
    return
  fi
  rendered=$(mktemp) || die "cannot prepare $target"
  bash "$here/render.sh" "$t/$template" "$rendered" || { rm -f "$rendered"; die "cannot render $template"; }
  put "$target" < "$rendered"
  rm -f "$rendered"
}
put_hook claude-settings.json .claude/settings.json
put_hook agy-hooks.json .agents/hooks.json
put_hook codex-hooks.json .codex/hooks.json
put .codex/config.toml < "$t/codex-config.toml"
for k in state reports memory; do [ -d "$d/$k" ] || put "$k/.keep" < /dev/null; done
put .gitignore < <(printf '%s\n' views/ state/resume/ state/.launch.lock/ state/launches/ state/continuation/ 'state/.statusline.cache*' '*.stackdump')
put .gitattributes < <(printf '* text=auto eol=lf\n')
if [ -e "$d/icon.png" ] || [ -L "$d/icon.png" ]; then
  kept="$kept icon.png"
  if [ -n "$icon" ] && ! cmp -s "$icon" "$d/icon.png"; then
    icon_pending='existing icon.png differs from the supplied PNG'
    echo "- Icon selection pending: $icon_pending." >&2
  fi
elif [ -n "$icon" ]; then
  put icon.png < "$icon"
fi

json_fields < "$d/.orchestrator.json" >/dev/null || die ".orchestrator.json does not parse: fix it by hand in $d"
if command -v node >/dev/null 2>&1; then
  for j in .claude/settings.json .agents/hooks.json .codex/hooks.json; do
    node -e 'JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))' "$d/$j" 2>/dev/null || die "$j does not parse: fix it by hand in $d"
  done
fi

if [ ! -e "$d/.git" ]; then git -C "$d" init -q || die "git init failed"; done_="$done_ git"; fi
if [ -n "${created[0]:-}" ]; then
  git -C "$d" add -- "${created[@]}" || die "cannot stage skeleton"
  if ! git -C "$d" diff --cached --quiet -- "${created[@]}"; then
    git -C "$d" commit -q -m "skeleton of the sub $name (created by the super)" --only -- "${created[@]}" ||
      die "cannot commit skeleton"
    done_="$done_ commit"
  fi
fi

echo "Sub $name in $d"
echo "- written:${done_:- nothing}"
[ -n "$kept" ] && echo "- already there, kept:$kept"
if [ "$register" = 1 ]; then
  wd=$(cd "$d" && (pwd -W 2>/dev/null || pwd))
  ans=$(bash "$here/orca.sh" "$ws" --whole repo add --path "$wd" --kind folder --environment local) ||
    die "Orca repo registration failed for $wd${ans:+: $ans}"
  fields=$(printf '%s\n' "$ans" | json_fields) &&
    [ "$(orca_field /ok literal)" = true ] ||
    die "Orca repo registration failed for $wd: $ans"
  id=$(orca_field /result/repo/id string)
  [ -n "$id" ] || die "Orca repo registration returned no repo ID for $wd"
  ans=$(bash "$here/orca.sh" "$ws" --whole project setup-update --setup "$id" --display-name "sub · $name" --environment local) ||
    die "Orca setup-update failed for repo $id${ans:+: $ans}"
  fields=$(printf '%s\n' "$ans" | json_fields) &&
    [ "$(orca_field /ok literal)" = true ] ||
    die "Orca setup-update failed for repo $id: $ans"
  echo "- Orca: registered as \"sub · $name\" ($id)"
  if ans=$(bash "$here/orca.sh" "$ws" --whole repo show --repo "id:$id" --environment local) &&
    fields=$(printf '%s\n' "$ans" | json_fields) &&
    [ "$(orca_field /ok literal)" = true ] && [ "$(orca_field /result/repo/id string)" = "$id" ]; then
    status=$(printf '%s\n' "$fields" | awk -F '\t' '
      $1 == "/result/repo/repoIcon/type" { type = $3 }
      $1 == "/result/repo/repoIcon/source" { source = $3 }
      $1 == "/result/repo/repoIcon/label" { label = $3 }
      END { if (type != "") print type (source == "" ? "" : "/" source) (label == "" ? "" : " (" label ")") }')
    if [ -n "$icon_pending" ]; then
      echo "- Orca repoIcon: unverified ($icon_pending; observed ${status:-absent})"
    elif [ -f "$d/icon.png" ] && [ "$status" != 'image/file (icon.png)' ]; then
      echo "- Orca repoIcon: unverified (expected image/file (icon.png); observed ${status:-absent})"
    else
      echo "- Orca repoIcon: ${status:-absent}"
    fi
  else
    echo "- Orca repoIcon: unverified (repo show failed)"
  fi
else
  echo "- Orca repoIcon: unverified (registration skipped)"
fi
echo "- Codex: the first Codex session in this folder asks the user to trust the folder and then its hooks (agent-support.md)."
echo "Next: fill CONTEXT.md's purpose, record the decision and icon status, then launch the sub (create-sub-orchestrator.md)."
