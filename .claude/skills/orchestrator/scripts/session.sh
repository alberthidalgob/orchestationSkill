#!/usr/bin/env bash
# session.sh: look up independent agent sessions in Orca's agent inventory.
#
#   session.sh pane <paneKey> <worktree>   print the reported orcaSessionId
#   session.sh alive <orcaSessionId> [<worktree>]
#   session.sh pane-for-id <orcaSessionId> [<worktree>]   print the current paneKey
#
# Exit 0 listed, 1 absent, 2 inventory unavailable or incomplete.

here=$(cd "$(dirname "$0")" && pwd)
case "${1:-}" in
  pane) [ "$#" = 3 ] || exit 2 ;;
  alive|pane-for-id) [ "$#" = 2 ] || [ "$#" = 3 ] || exit 2 ;;
  *) exit 2 ;;
esac

args=(agent list --json)
[ -z "${3:-}" ] || args+=(--worktree "$3")
# Through orca.sh so the call is pinned to the local Orca (an exported ORCA_ENVIRONMENT never
# reroutes it). orca.sh wants an orchestrator folder; this read needs none, so it gets an empty
# stand-in (no debug line for a lookup).
stand=$(mktemp -d) || exit 2
printf '{}\n' > "$stand/.orchestrator.json"
answer=$(bash "$here/orca.sh" "$stand" --whole "${args[@]}"); rc=$?
rm -rf -- "$stand"
[ "$rc" = 0 ] || exit 2
fields=$(printf '%s\n' "$answer" | awk -f "$here/json-fields.awk") || exit 2
MODE="$1" MATCH="$2" awk -F '\t' '
  function id(value) { sub(/^orca_session_id:/, "", value); return value }
  $1 == "/ok" && $2 == "literal" && $3 == "true" { ok = 1 }
  $1 == "/result/agents" && $2 == "[" { array = 1 }
  $1 == "/result/truncated" && $3 == "true" { truncated = 1 }
  $1 ~ /^\/result\/agents\/[0-9]+\/(orcaSessionId|paneKey)$/ && $2 == "string" {
    split($1, path, "/")
    rows[path[4],path[5]] = $3
    seen[path[4]] = 1
  }
  END {
    if (!ok || !array) exit 2
    for (i in seen) {
      session = rows[i,"orcaSessionId"]
      if (session == "") continue
      if (ENVIRON["MODE"] != "pane" && id(session) == id(ENVIRON["MATCH"])) {
        if (ENVIRON["MODE"] == "alive") exit 0
        pane = rows[i,"paneKey"]
        if (pane == "" || ++matches > 1) exit 2
      }
      if (ENVIRON["MODE"] == "pane" && rows[i,"paneKey"] == ENVIRON["MATCH"]) {
        print session
        exit 0
      }
    }
    if (matches == 1) { print pane; exit 0 }
    exit (truncated ? 2 : 1)
  }' <<< "$fields"
