#!/usr/bin/env bash
# pile.sh: the pile of items the subs leave for the super (references/pile.md).
#
# Each sub appends its items to its own outbox, <sub folder>/reports/outbox.md.
# The pile is every open item of every outbox. The super and each sub write
# closures in their own reports/pile-log.md. Both files are append-only.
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
#   pile.sh close-if-open <workspace> "<outcome>" <item ID>
#   pile.sh close-task <folder> <task ID>        close that task's open items
#   pile.sh focus <sub folder>                  in focus: <task ID> | out of focus | setup | unparsed (read-only)
#   pile.sh set-focus <super folder> task <task ID> <project>... | project <project> | setup | clear
#                                               writes state/focus.md, the one format focus reads
#   pile.sh root  <folder>                      the nearest folder at or above it with a .orchestrator.json
#
# Only bash, grep, sed, awk, sort and date: no Python, no Node.

set -eu
here=$(cd "$(dirname "$0")" && pwd)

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
  local ws=$1 closed f box=${2:-}
  closed=$(closed_ids "$ws" | tr '\n' ' ')
  { if [ -n "$box" ]; then
      if [ -f "$box" ]; then printf '%s\n' "$box"; fi
    else
      outboxes "$ws"
    fi; } | while IFS= read -r f; do
    local_closed=$(closed_ids "${f%/reports/outbox.md}" | tr '\n' ' ')
    tr -d '\r' < "$f" | awk -v closed=" $closed $local_closed " '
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


root_of() { # root_of <path>: the nearest folder, at or above it, with a .orchestrator.json
  local d=${1//$'\r'/} parent
  d=${d//\\//}
  d=$(CDPATH= cd -P -- "$d" 2>/dev/null && pwd) || return 1
  while [ ! -f "$d/.orchestrator.json" ]; do
    # ${d%/}: Git Bash reads "//.." as "//", so "/" + "/.." would never end the walk.
    parent=$(CDPATH= cd -P -- "${d%/}/.." 2>/dev/null && pwd) || return 1
    [ "$parent" != "$d" ] || return 1
    d=$parent
  done
  printf '%s\n' "$d"
}

super_of() { # super_of <folder>: the nearest parent folder whose .orchestrator.json says "level": "super"
  local d=$1 parent
  while :; do
    parent=$(CDPATH= cd -P -- "${d%/}/.." 2>/dev/null && pwd) || return 1
    [ "$parent" != "$d" ] || return 1
    d=$parent
    if [ -f "$d/.orchestrator.json" ] &&
      tr -d '\r\n' 2>/dev/null < "$d/.orchestrator.json" | grep -q '"level"[[:space:]]*:[[:space:]]*"super"'; then
      printf '%s\n' "$d"; return 0
    fi
  done
}

take_close_lock() {
  mkdir -p "$1/reports"
  close_lock="$1/reports/.pile.lock"
  bash "$here/lock.sh" take "$close_lock" "${ORCHESTRATOR_LOCK_TIMEOUT:-30}" --pid $$
  trap 'bash "$here/lock.sh" drop "$close_lock" --pid $$' EXIT
}

log_closed() {
  local ws=$1 outcome=$2 log id
  shift 2
  [ "$#" -gt 0 ] || return 0
  log="$ws/reports/pile-log.md"
  [ -f "$log" ] || printf '# Pile log\n\nAppend-only. One line per closed item (references/pile.md).\n\n' > "$log"
  for id in "$@"; do
    printf -- '- %s · %s · %s\n' "$id" "$(now)" "$outcome" >> "$log"
  done
  echo "closed: $*"
}

# parse_focus < focus.md: the focus line, as tab-separated "task <ID> <projects>", "project <name>",
# "setup", "none" (no focus line) or "unparsed". The format (set-focus writes it, keys in any case):
#   - Task: <task ID> · projects: <a>, <b> · since <time>
#   - Project: <name> · since <time>
#   - Setup: since <time>
# The first valid line wins. "unparsed": no valid line, and a line that tries to be one (it starts
# with task, project or setup) or no "- " line at all.
parse_focus() {
  tr -d '\r' | awk '
    function trim(s) { gsub(/`/, "", s); sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    { l = tolower($0) }
    l ~ /^- task:/ {
      n = split(substr($0, 8), p, / · /); id = trim(p[1]); list = ""
      for (i = 2; i <= n; i++) { s = trim(p[i]); if (tolower(s) ~ /^projects:/) list = trim(substr(s, 10)) }
      if (id != "" && id !~ /[[:space:]]/ && list != "") { printf "task\t%s\t%s\n", id, list; found = 1; exit }
    }
    l ~ /^- project:/ {
      split(substr($0, 11), p, / · /); name = trim(p[1])
      if (name != "" && name !~ /,/) { printf "project\t%s\n", name; found = 1; exit }
    }
    l ~ /^- setup:/ { print "setup"; found = 1; exit }
    l ~ /^[-*#[:space:]]*(task|project|setup)/ { tried = 1 }
    /^- / { bullets = 1 }
    /[^[:space:]]/ && !/^#/ { text = 1 }
    END {
      if (found) exit
      if (tried || (text && !bullets)) print "unparsed"; else print "none"
    }'
}

cmd=${1:-}; [ -n "$cmd" ] || die "no command (add, list, show, count, close, focus, set-focus, root)"; shift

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
      if [ -n "$out" ]; then
        printf '%s\n' "$out"; found=1
        if closed_ids "${f%/reports/outbox.md}" | grep -Fxq -- "$id"; then
          echo "(closed: see the sub's reports/pile-log.md)"
        fi
      fi
    done < <(outboxes "$ws")
    [ $found -eq 1 ] || die "no item $id"
    if closed_ids "$ws" | grep -Fxq -- "$id"; then echo "(closed: see reports/pile-log.md)"; fi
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

  close|close-if-open)
    [ $# -ge 3 ] || die "usage: close <workspace> \"<outcome>\" <item ID>..."
    ws=$1; outcome=$2; shift 2
    [ -n "$outcome" ] || die "empty outcome"
    take_close_lock "$ws"
    open=$(open_rows "$ws" | cut -f3)
    # Called with an item ID first: name the order instead of "<outcome> is not an open item".
    if printf '%s\n' "$open" | grep -qxF -- "$outcome" && ! printf '%s\n' "$open" | grep -qxF -- "$1"; then
      die "the outcome comes before the item IDs: close <workspace> \"<outcome>\" <item ID>..."
    fi
    if [ "$cmd" = close-if-open ]; then
      [ "$#" = 1 ] || die "usage: close-if-open <workspace> <outcome> <item ID>"
      if ! grep -Fxq -- "$1" <<< "$open"; then
        item=$(bash "$0" show "$ws" "$1") || exit 1
        if grep -Fq '(closed: see ' <<< "$item"; then exit 0; fi
      fi
    fi
    for id in "$@"; do
      printf '%s\n' "$open" | grep -Fxq -- "$id" || die "$id is not an open item"
    done
    log_closed "$ws" "$outcome" "$@"
    ;;

  close-task)
    [ "$#" = 2 ] || die "usage: close-task <folder> <task ID>"
    local_folder=$(root_of "$1") || die "no orchestrator folder at $1"
    if grep -Eq '"level"[[:space:]]*:[[:space:]]*"super"' "$local_folder/.orchestrator.json"; then
      ws=$local_folder; box=
      [ -d "$ws/subs" ] || exit 0
    else
      box="$local_folder/reports/outbox.md"
      [ -f "$box" ] || exit 0
      ws=$(super_of "$local_folder") || exit 0
    fi
    take_close_lock "$local_folder"
    ids=()
    while IFS= read -r id; do ids+=("$id"); done < <(
      open_rows "$ws" "$box" | TASK="$2" awk -F '\t' '$4 == ENVIRON["TASK"] { print $3 }')
    if [ -n "${ids[0]:-}" ]; then log_closed "$local_folder" "task $2 closed" "${ids[@]}"; fi
    ;;

  focus)
    # Read-only: whether this sub is in the super's focus, from the super's state/focus.md.
    # Prints "in focus: <task ID>", "in focus: <project> (no task)", "out of focus", "setup",
    # or "unparsed" when the file has a focus line not in the format set-focus writes.
    [ $# -eq 1 ] || die "usage: focus <sub folder>"
    out_of_focus() { echo "out of focus"; exit 0; }
    folder=$(root_of "$1") || out_of_focus
    cfg=$(tr -d '\r\n' 2>/dev/null < "$folder/.orchestrator.json") || out_of_focus
    # The sub's projects: the names in "projects", and the sub's own name.
    projects=$(printf '%s' "$cfg" | sed -n 's/.*"projects"[[:space:]]*:[[:space:]]*\[\([^]]*\)\].*/\1/p' |
      grep -o '"name"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/' || true)
    own=$(printf '%s' "$cfg" | sed 's/"projects"[[:space:]]*:[[:space:]]*\[[^]]*\]//' |
      sed -n 's/.*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)
    projects=$(printf '%s\n%s\n' "$projects" "$own" | sed '/^$/d' | tr '[:upper:]' '[:lower:]')
    [ -n "$projects" ] || out_of_focus
    super=$(super_of "$folder") || out_of_focus
    [ -f "$super/state/focus.md" ] || out_of_focus
    parsed=$(parse_focus < "$super/state/focus.md") || out_of_focus
    in_list() { # in_list <comma-separated names>: one of them is a project of this sub (any case)
      local name
      while IFS= read -r name; do
        name=$(printf '%s' "$name" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]')
        [ -n "$name" ] && printf '%s\n' "$projects" | grep -qxF -- "$name" && return 0
      done < <(printf '%s\n' "$1" | tr ',' '\n')
      return 1
    }
    IFS=$'\t' read -r kind value list <<< "$parsed"
    case "$kind" in
      setup|unparsed) echo "$kind" ;;
      task) if in_list "$list"; then echo "in focus: $value"; else out_of_focus; fi ;;
      project) if in_list "$value"; then echo "in focus: $value (no task)"; else out_of_focus; fi ;;
      *) out_of_focus ;;
    esac
    ;;

  set-focus)
    # Writes the super's state/focus.md focus line, the one format focus reads (references/pile.md).
    [ $# -ge 2 ] || die "usage: set-focus <super folder> task <task ID> <project>... | project <project> | setup | clear"
    super=$(root_of "$1") || die "no orchestrator folder at $1"
    tr -d '\r\n' < "$super/.orchestrator.json" | grep -q '"level"[[:space:]]*:[[:space:]]*"super"' ||
      die "not a super's folder: $super"
    form=$2; shift 2
    word_ok() { case "$1" in ''|*[[:space:]]*|*·*|*,*|*'`'*) return 1 ;; esac; }
    since="since $(now)"
    case "$form" in
      task)
        [ $# -ge 2 ] || die "usage: set-focus <super folder> task <task ID> <project>..."
        word_ok "$1" || die "bad task ID: $1"
        line="- Task: $1 · projects: "; shift
        sep=""
        for p in "$@"; do
          case "$p" in ''|*·*|*,*|*'`'*) die "bad project name: $p" ;; esac
          line="$line$sep$p"; sep=", "
        done
        line="$line · $since" ;;
      project)
        [ $# -eq 1 ] || die "usage: set-focus <super folder> project <project>"
        case "$1" in ''|*·*|*,*|*'`'*) die "bad project name: $1" ;; esac
        line="- Project: $1 · $since" ;;
      setup) [ $# -eq 0 ] || die "usage: set-focus <super folder> setup"; line="- Setup: $since" ;;
      clear) [ $# -eq 0 ] || die "usage: set-focus <super folder> clear"; line="" ;;
      *) die "bad focus form: $form. The focus is one of: task <task ID> <project>..., project <project>, setup, clear. Free text goes in the task's spec, not the focus." ;;
    esac
    file="$super/state/focus.md"
    if [ -z "$line" ] && [ ! -f "$file" ]; then echo "focus: cleared"; exit 0; fi
    mkdir -p "$super/state"
    tmp=$(mktemp "$super/state/.focus.md.XXXXXX") || die "cannot write in $super/state"
    # Keep the other lines (out-of-focus list, open questions); replace every focus line with the
    # new one. clear drops the focus lines only, so open questions survive.
    if [ -f "$file" ]; then
      tr -d '\r' < "$file" | awk -v line="$line" '
        { l = tolower($0) }
        l ~ /^[-*[:space:]]*(task|project|setup)[[:space:]:]/ { if (!done && line != "") print line; done = 1; next }
        { print }
        END { if (!done && line != "") print line }' > "$tmp"
    else
      printf '# Focus\n\n%s\n' "$line" > "$tmp"
    fi || { rm -f -- "$tmp"; die "cannot write $file"; }
    mv -f -- "$tmp" "$file" || { rm -f -- "$tmp"; die "cannot write $file"; }
    if [ -z "$line" ]; then echo "focus: cleared"; else printf 'focus: %s\n' "${line#- }"; fi
    ;;

  root)
    # The orchestrator folder a path belongs to: the nearest one, upwards, with a .orchestrator.json.
    [ $# -eq 1 ] || die "usage: root <folder>"
    root_of "$1" || die "no .orchestrator.json at or above $1"
    ;;

  *) die "unknown command: $cmd" ;;
esac
