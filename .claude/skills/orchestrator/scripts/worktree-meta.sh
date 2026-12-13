#!/usr/bin/env bash
# worktree-meta.sh <super workspace>: copy each registered sub's status line to its Orca comment.
# This is optional. Missing worktrees are skipped and errors never fail the caller.

set -o pipefail

warn() { printf 'worktree-meta.sh: %s\n' "$*" >&2; }
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd) || { warn 'cannot locate the skill scripts'; exit 0; }

has_level() {
  [ -f "$1/.orchestrator.json" ] &&
    awk -f "$here/json-fields.awk" "$1/.orchestrator.json" 2>/dev/null | awk -F '\t' -v level="$2" '
      $1 == "/level" && $2 == "string" && $3 == level { found = 1 }
      END { exit !found }'
}

if [ "$#" -ne 1 ]; then warn 'usage: worktree-meta.sh <super workspace>'; exit 0; fi
workspace=${1//$'\r'/}
workspace=${workspace//\\//}
if ! has_level "$workspace" super; then warn "not a super workspace: $workspace"; exit 0; fi

# Use a temporary wrapper folder so a debug-enabled workspace does not log the lookups.
stand=$(mktemp -d) || { warn 'cannot create a temporary folder'; exit 0; }
trap 'rm -f -- "$stand/.orchestrator.json"; rmdir -- "$stand"' EXIT
printf '{}\n' > "$stand/.orchestrator.json" || { warn 'cannot prepare the temporary folder'; exit 0; }

for sub in "$workspace"/subs/*; do
  has_level "$sub" sub || continue
  path=$(CDPATH= cd -- "$sub" && (pwd -W 2>/dev/null || pwd -P)) || { warn "cannot resolve $sub"; continue; }
  selector="path:$path"

  answer=$(bash "$here/orca.sh" "$stand" --whole worktree show --worktree "$selector" --environment local 2>/dev/null)
  shown=$?
  fields=$(printf '%s\n' "$answer" | awk -f "$here/json-fields.awk" 2>/dev/null) || fields=''
  if [ "$shown" -ne 0 ]; then
    error=$(awk -F '\t' '$1 == "/error/code" && $2 == "string" { print $3 }' <<< "$fields")
    [ "$error" = selector_not_found ] || warn "could not look up $path${error:+ ($error)}"
    continue
  fi

  line=$(ORCHESTRATOR_STATUSLINE_READ_ONLY=1 bash "$here/statusline.sh" "$sub" </dev/null | awk '
    { gsub(/\r/, ""); gsub(sprintf("%c", 27) "\\[[0-?]*[ -/]*[@-~]", "") }
    NF && !printed { print; printed = 1 }') || line=''
  if [ -z "$line" ]; then warn "no status line for $path"; continue; fi

  # json-fields.awk keeps JSON string escapes. Encode the line for an exact comparison.
  COMMENT="$line" awk -F '\t' '
    $1 == "/ok" && $2 == "literal" && $3 == "true" { ok = 1 }
    $1 == "/result/worktree" && $2 == "{" { worktree = 1 }
    $1 == "/result/worktree/comment" && $2 == "string" { comment = $3 }
    END {
      if (!ok || !worktree) exit 2
      line = ENVIRON["COMMENT"]
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (c == "\\" || c == "\"") encoded = encoded "\\"
        if (c == "\t") c = "\\t"
        encoded = encoded c
      }
      exit (comment != encoded)
    }' <<< "$fields"
  case "$?" in
    0) continue ;;
    2) warn "could not read the comment for $path"; continue ;;
  esac

  if ! bash "$here/orca.sh" "$stand" worktree set --worktree "$selector" --comment "$line" --environment local >/dev/null 2>&1; then
    warn "could not set the comment for $path"
  fi
done
exit 0
