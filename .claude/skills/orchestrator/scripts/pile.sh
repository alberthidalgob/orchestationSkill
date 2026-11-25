#!/usr/bin/env bash
# pile.sh: the pile of items the subs leave for the super (references/pile.md).
#
# Each sub appends its items to its own outbox, <sub folder>/reports/outbox.md.
# The pile is every open item of every outbox; an item is closed when the super
# records it in <workspace>/reports/pile-log.md. Nothing is ever edited: both
# files are append-only.
#
# Usage:
#   pile.sh add   <sub folder> <task ID> <type> <flag> [<re>]   (body on stdin)
#       type: question | decision | task | report | answer
#       flag: waiting (the sub cannot go on without the answer) | -
#       re:   for an answer, the ID of the super's question (Q-NNN)
#   pile.sh list  <workspace>                   open items, in the order to take them
#   pile.sh show  <workspace> <item ID>         one item with its body
#   pile.sh count <workspace>                   open items per type, for the status line
#   pile.sh close <workspace> "<outcome>" <item ID>...
#   pile.sh focus <sub folder>                  in focus: <task ID> | out of focus | setup (read-only)
#
# Only bash, grep, sed, awk, sort and date: no Python, no Node.

set -eu

die() { echo "pile.sh: $*" >&2; exit 1; }
now() { date '+%Y-%m-%d %H:%M'; }

outboxes() { # every sub outbox under a workspace
  local ws=$1 f
  for f in "$ws"/subs/*/reports/outbox.md; do
    [ -f "$f" ] && printf '%s\n' "$f"
  done
  return 0
}

closed_ids() { # IDs already closed by the super
  local log="$1/reports/pile-log.md"
  [ -f "$log" ] || return 0
  sed -n 's/^- \(P-[A-Za-z0-9_-]*-[0-9][0-9]*\) · .*/\1/p' "$log" | tr -d '\r'
}

# All open headers as tab-separated rows: rank, time, id, task, type, flag, re
open_rows() {
  local ws=$1 closed f
  closed=$(closed_ids "$ws" | tr '\n' ' ')
  outboxes "$ws" | while IFS= read -r f; do
    tr -d '\r' < "$f" | awk -v closed=" $closed " '
      /^### P-/ {
        line = substr($0, 5)
        n = split(line, p, / · /)
        id = p[1]; t = p[2]; task = p[3]; type = p[4]; flag = p[5]; re = (n >= 6 ? p[6] : "-")
        if (index(closed, " " id " ")) next
        if (type == "answer") rank = 1
        else if ((type == "question" || type == "decision") && flag == "waiting") rank = 2
        else if (type == "question" || type == "decision") rank = 3
        else if (type == "task") rank = 4
        else rank = 5
        printf "%d\t%s\t%s\t%s\t%s\t%s\t%s\n", rank, t, id, task, type, flag, re
      }'
  done | sort -t "$(printf '\t')" -k1,1n -k2,2
}

cmd=${1:-}; [ -n "$cmd" ] || die "no command (add, list, show, count, close, focus)"; shift

case "$cmd" in
  add)
    [ $# -ge 4 ] || die "usage: add <sub folder> <task ID> <type> <flag> [<re>]"
    sub=$1; task=$2; type=$3; flag=$4; re=${5:-}
    [ -d "$sub" ] || die "no such sub folder: $sub"
    case "$type" in question|decision|task|report|answer) ;; *) die "bad type: $type" ;; esac
    case "$flag" in waiting|-) ;; *) die "bad flag: $flag (waiting or -)" ;; esac
    if [ "$type" = answer ]; then
      case "$re" in Q-[0-9]*) ;; *) die "an answer needs the question ID (Q-NNN)" ;; esac
    fi
    case "$task" in *" · "*) die "bad task ID: $task" ;; esac
    name=$(basename "$(cd "$sub" && pwd)")
    box="$sub/reports/outbox.md"
    mkdir -p "$sub/reports"
    [ -f "$box" ] || printf '# Outbox of %s\n\nAppend-only. Written with pile.sh; read by the super (references/pile.md).\n' "$name" > "$box"
    last=$(tr -d '\r' < "$box" | sed -n "s/^### P-$name-\([0-9][0-9]*\) · .*/\1/p" | sort -n | tail -1)
    next=$(printf '%03d' $(( 10#${last:-0} + 1 )))
    id="P-$name-$next"
    body=$(cat)
    [ -n "$(printf '%s' "$body" | tr -d '[:space:]')" ] || die "empty body"
    header="### $id · $(now) · $task · $type · $flag"
    [ -n "$re" ] && header="$header · $re"
    # A body line that looks like a header would split the item: indent it.
    { printf '\n%s\n' "$header"; printf '%s\n' "$body" | sed 's/^###/    ###/'; } >> "$box"
    echo "$id"
    ;;

  list)
    [ $# -eq 1 ] || die "usage: list <workspace>"
    rows=$(open_rows "$1")
    [ -n "$rows" ] || { echo "pile empty"; exit 0; }
    printf '%s\n' "$rows" | awk -F '\t' '{
      extra = ($6 == "waiting" ? " · waiting" : "") ($7 != "-" ? " · re " $7 : "")
      printf "%s · %s · %s · %s%s\n", $3, $2, $4, $5, extra }'
    ;;

  show)
    [ $# -eq 2 ] || die "usage: show <workspace> <item ID>"
    ws=$1; id=$2
    found=0
    while IFS= read -r f; do
      out=$(tr -d '\r' < "$f" | awk -v id="$id" '
        /^### P-/ { on = (index($0, "### " id " · ") == 1) }
        on { print }')
      if [ -n "$out" ]; then printf '%s\n' "$out"; found=1; fi
    done < <(outboxes "$ws")
    [ $found -eq 1 ] || die "no item $id"
    if closed_ids "$ws" | grep -qx "$id"; then echo "(closed: see reports/pile-log.md)"; fi
    ;;

  count)
    [ $# -eq 1 ] || die "usage: count <workspace>"
    open_rows "$1" | awk -F '\t' '
      { n[$5]++; if ($6 == "waiting") w++ }
      END {
        if (NR == 0) { print "pile empty"; exit }
        split("answer question decision task report", order, " ")
        s = ""
        for (i = 1; i <= 5; i++) { k = order[i]; if (n[k]) {
          label = k (n[k] > 1 ? "s" : "")
          s = s (s ? " · " : "") n[k] " " label } }
        if (w) s = s " (" w " waiting)"
        print "pile: " s }'
    ;;

  close)
    [ $# -ge 3 ] || die "usage: close <workspace> \"<outcome>\" <item ID>..."
    ws=$1; outcome=$2; shift 2
    [ -n "$outcome" ] || die "empty outcome"
    log="$ws/reports/pile-log.md"
    mkdir -p "$ws/reports"
    [ -f "$log" ] || printf '# Pile log\n\nAppend-only. One line per closed item (references/pile.md).\n\n' > "$log"
    open=$(open_rows "$ws" | cut -f3)
    for id in "$@"; do
      printf '%s\n' "$open" | grep -qx "$id" || die "$id is not an open item"
    done
    for id in "$@"; do
      printf -- '- %s · %s · %s\n' "$id" "$(now)" "$outcome" >> "$log"
    done
    echo "closed: $*"
    ;;

  focus)
    # Read-only: whether this sub is in the super's focus, from the super's state/focus.md.
    # Prints one of "in focus: <task ID>", "out of focus" or "setup". Unknown counts as out of focus.
    [ $# -eq 1 ] || die "usage: focus <sub folder>"
    sub=${1//$'\r'/}; sub=${sub//\\//}
    out_of_focus() { echo "out of focus"; exit 0; }
    folder=$(CDPATH= cd -P -- "$sub" 2>/dev/null && pwd) || out_of_focus
    cfg=$(tr -d '\r\n' 2>/dev/null < "$folder/.orchestrator.json") || out_of_focus
    # The sub's projects: the names in "projects", and the sub's own name.
    projects=$(printf '%s' "$cfg" | sed -n 's/.*"projects"[[:space:]]*:[[:space:]]*\[\([^]]*\)\].*/\1/p' |
      grep -o '"name"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/' || true)
    own=$(printf '%s' "$cfg" | sed 's/"projects"[[:space:]]*:[[:space:]]*\[[^]]*\]//' |
      sed -n 's/.*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
    projects=$(printf '%s\n%s\n' "$projects" "$own" | sed '/^$/d')
    [ -n "$projects" ] || out_of_focus
    # The super: the nearest parent folder whose .orchestrator.json says "level": "super".
    super=""
    while :; do
      # ${folder%/}: Git Bash reads "//.." as "//", so "/" + "/.." would never end the walk.
      parent=$(CDPATH= cd -P -- "${folder%/}/.." 2>/dev/null && pwd) || out_of_focus
      [ "$parent" != "$folder" ] || out_of_focus
      folder=$parent
      if [ -f "$folder/.orchestrator.json" ] &&
        tr -d '\r\n' 2>/dev/null < "$folder/.orchestrator.json" | grep -q '"level"[[:space:]]*:[[:space:]]*"super"'; then
        super=$folder; break
      fi
    done
    focus=$(tr -d '\r' 2>/dev/null < "$super/state/focus.md") || out_of_focus
    if printf '%s\n' "$focus" | grep -q '^- Setup:'; then echo setup; exit 0; fi
    in_list() { # in_list <comma-separated names>: one of them is a project of this sub
      local name
      while IFS= read -r name; do
        name=$(printf '%s' "$name" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/`//g')
        [ -n "$name" ] && printf '%s\n' "$projects" | grep -qxF -- "$name" && return 0
      done < <(printf '%s\n' "$1" | tr ',' '\n')
      return 1
    }
    task=$(printf '%s\n' "$focus" | sed -n 's/^- Task:[[:space:]]*`\{0,1\}\([^ ·`]*\).*/\1/p' | head -1)
    list=$(printf '%s\n' "$focus" | sed -n 's/^- Task:.*projects:[[:space:]]*\([^·]*\).*/\1/p' | head -1)
    if [ -n "$task" ] && in_list "$list"; then echo "in focus: $task"; exit 0; fi
    # A project with no task yet (pile.md, "Focus").
    project=$(printf '%s\n' "$focus" | sed -n 's/^- Project:[[:space:]]*\([^·]*\).*/\1/p' | head -1)
    if [ -z "$task" ] && [ -n "$project" ] && in_list "$project"; then
      echo "in focus: $(printf '%s' "$project" | sed 's/[[:space:]]*$//; s/`//g') (no task)"; exit 0
    fi
    out_of_focus
    ;;

  *) die "unknown command: $cmd" ;;
esac
