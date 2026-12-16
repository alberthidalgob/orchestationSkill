#!/usr/bin/env bash
# session.sh: look up independent agent sessions in Orca's agent inventory.
#
#   session.sh pane <paneKey> <worktree>   print the reported orcaSessionId
#   session.sh alive <orcaSessionId> [<worktree>]
#   session.sh pane-for-id <orcaSessionId> [<worktree>]   print the current paneKey
#   session.sh terminal-pane <handle> <worktree>   print the live terminal's paneKey
#   session.sh absent <folder> <lock identity>  verify absence from a complete inventory
#   session.sh replace-lock <folder> [<session> <terminal> [<pane>]]   check and drop a dead sub's lock
#   session.sh no-terminal <folder>   verify no live terminal remains
#
# Exit 0 listed, 1 absent, 2 inventory unavailable or incomplete.

here=$(cd "$(dirname "$0")" && pwd)

inventory() {
  local answer
  answer=$(MSYS_NO_PATHCONV=1 orca "$@" --environment local --json) || return 2
  printf '%s\n' "$answer" | awk -f "$here/json-fields.awk" || return 2
}

terminal_status() {
  local terminals
  terminals=$(inventory terminal list --worktree "path:$1") || return 2
  awk -F '\t' -v handle="${2:-}" '
    $1 == "/ok" && $3 == "true" { ok = 1 }
    $1 == "/result/terminals" && $2 == "[" { array = 1 }
    $1 == "/result/truncated" && $3 == "true" { truncated = 1 }
    $1 ~ /^\/result\/terminals\/[0-9]+\// {
      depth = split($1, p, "/"); seen[p[4]] = 1
      if (depth == 5) rows[p[4],p[5]] = $3
    }
    END {
      if (!ok || !array || truncated) exit 2
      for (i in seen) {
        if (handle != "" && rows[i,"handle"] == "") exit 2
        if ((handle == "" || rows[i,"handle"] == handle) &&
            rows[i,"state"] != "exited" && rows[i,"status"] != "exited") exit 1
      }
    }' <<< "$terminals"
}

dispatch_exited() {
  local answer fields
  answer=$(MSYS_NO_PATHCONV=1 orca orchestration worker-show --dispatch "$1" --environment local --json)
  fields=$(awk -f "$here/json-fields.awk" <<< "$answer") || return 2
  awk -F '\t' '
    $1 == "/ok" && $3 == "true" { ok = 1 }
    $1 ~ /^\/result\/(liveness|projection\/liveness\/verdict)$/ && $3 == "exited" { dead = 1 }
    $1 == "/error/code" && $3 ~ /^(dispatch_not_found|worker_not_found)$/ { absent = 1 }
    END { exit (absent ? 0 : (!ok ? 2 : !dead)) }' <<< "$fields"
}

case "${1:-}" in
  terminal-pane)
    [ "$#" = 3 ] || exit 2
    fields=$(inventory terminal list --worktree "$3") || exit 2
    awk -F '\t' -v handle="$2" '
      $1 == "/ok" && $3 == "true" { ok = 1 }
      $1 == "/result/terminals" && $2 == "[" { array = 1 }
      $1 ~ /^\/result\/terminals\/[0-9]+\/(handle|paneKey|tabId|leafId|state|status)$/ && $2 == "string" {
        split($1, p, "/"); rows[p[4],p[5]] = $3; seen[p[4]] = 1
      }
      END {
        if (!ok || !array) exit 2
        for (i in seen) {
          if (rows[i,"handle"] != handle || rows[i,"state"] == "exited" || rows[i,"status"] == "exited") continue
          pane = rows[i,"paneKey"]
          if (pane == "" && rows[i,"tabId"] != "" && rows[i,"leafId"] != "") {
            pane = rows[i,"tabId"] ":" rows[i,"leafId"]
          }
          if (pane != "") print pane
          exit (pane == "")
        }
        exit 1
      }' <<< "$fields"
    exit $? ;;
  no-terminal) [ "$#" = 2 ] || exit 2; terminal_status "$2"; exit $? ;;
  absent)
    [ "$#" = 3 ] || exit 2
    case "$3" in
      term_*) terminal_status "$2" "$3"; exit $? ;;
      ctx_*) dispatch_exited "$3"; exit $? ;;
      orca_session_id:*)
        rc=0; bash "$0" alive "$3" "path:$2" >/dev/null || rc=$?
        case "$rc" in 0) exit 1 ;; 1) exit 0 ;; *) exit 2 ;; esac ;;
      *) exit 2 ;;
    esac ;;
  replace-lock)
    [ "$#" = 2 ] || [ "$#" = 4 ] || [ "$#" = 5 ] || exit 2
    lock="$2/state/lock.md"
    [ -e "$lock" ] || exit 0
    before=$(cat -- "$lock") || exit 2
    id=$(bash "$here/lock.sh" session-owner "$lock") || exit 2
    expected_pane=
    if [ "$#" -ge 4 ] && [ "$id" != "$3" ] && [ "$id" != "$4" ]; then
      if [[ "$id" == orca_session_id:* ]] && [ -n "${5:-}" ]; then
        expected_pane=$5
      else
        echo "session.sh: $id holds the lock for $2" >&2
        exit 1
      fi
    fi
    terminal_status "$2" || exit $?
    case "$id" in
      ctx_*) dispatch_exited "$id" || exit $? ;;
      orca_session_id:*)
        # A paneless terminal agent may remain listed. A chat has no pane by design.
        grep -Eq '^(- )?Kind: `?agent session([[:space:]`]|$)' <<< "$before" || exit 2
        agents=$(inventory agent list --worktree "path:$2") || exit 2
        awk -F '\t' -v id="${id#orca_session_id:}" -v pane="$expected_pane" '
          $1 == "/ok" && $3 == "true" { ok = 1 }
          $1 == "/result/agents" && $2 == "[" { array = 1 }
          $1 == "/result/truncated" && $3 == "true" { truncated = 1 }
          $1 ~ /^\/result\/agents\/[0-9]+\/(orcaSessionId|kind|surface|paneKey)$/ {
            split($1, p, "/"); rows[p[4],p[5]] = $3; seen[p[4]] = 1
          }
          END {
            if (!ok || !array || truncated) exit 2
            for (i in seen) {
              session = rows[i,"orcaSessionId"]; sub(/^orca_session_id:/, "", session)
              if (session != id) continue
              if (rows[i,"kind"] ~ /chat|bot/ || rows[i,"surface"] == "chat") exit 1
              if (rows[i,"paneKey"] == pane) matched = 1
            }
            if (pane != "" && !matched) exit 1
          }' <<< "$agents" || exit $? ;;
    esac
    bash "$here/lock.sh" session-drop "$lock" "$id" "$before" || exit 2
    printf 'Released the dead session lock for %s.\n' "$id"
    exit 0 ;;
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
