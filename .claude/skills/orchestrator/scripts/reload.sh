#!/usr/bin/env bash
# reload.sh: reload an orchestrator's memory into its session (references/memory.md).
#
# Run by Claude Code's SessionStart hook (startup, resume, clear, compact), set in
# each orchestrator folder's .claude/settings.json (templates/claude-settings.json).
# What it prints enters the model's context. It prints the content of the files,
# never an instruction to read them: the model treats hook output as context.
#
# Also Antigravity's PreInvocation hook (.agents/hooks.json, templates/agy-hooks.json):
# at the first model call of each user turn (invocationNum 0) it prints the same
# memory as {"injectSteps":[{"ephemeralMessage":"..."}]}, and {} on the other calls.
#
# Can also be run by hand: reload.sh [--summary] [<orchestrator folder>]. With a folder it
# never reads stdin, so it does not wait for one that stays open (SI-017).
# The "Usage limit" section runs continuation.sh scan only in full mode and only with launch
# records. The manual wake hint for a paused checkpoint quotes its paths as the scan command does.
# Only bash, grep, sed, tr, awk, git, sha256sum and timeout. Always exits 0: a failing
# hook must not block a session.

export PATH="/usr/bin:/bin:$PATH"   # a hook run through cmd /c may start bash without them

options=()
if [ "${1:-}" = --summary ]; then
  options=(--summary)
  shift
elif [ "${2:-}" = --summary ]; then
  options=(--summary)
fi

input=""
if [ -z "${1:-}" ] && [ ! -t 0 ]; then input=$(timeout 3 cat 2>/dev/null || true); fi

field() { # value of a "key":"value" pair in the hook's JSON input
  printf '%s' "$input" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1
}

dir=${1:-${CLAUDE_PROJECT_DIR:-}}
[ -n "$dir" ] || dir=$(field cwd | tr '\\' '/' | sed 's#//*#/#g')
[ -n "$dir" ] || dir=$(pwd)
source=$(field source); source=${source:-manual}
here=$(cd "$(dirname "$0")" && pwd)

if [ "$(field hookEventName)" = PreInvocation ]; then   # Antigravity
  n=$(printf '%s' "$input" | sed -n 's/.*"invocationNum"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' | head -1)
  if [ "${n:-0}" != 0 ]; then echo '{}'; exit 0; fi
  out=$(RELOAD_SOURCE="turn start" bash "$0" "${options[@]}" "$dir" < /dev/null 2>/dev/null |
    LC_ALL=C tr -d '\000-\010\013\014\016-\037')
  [ -n "$out" ] || { echo '{}'; exit 0; }
  esc=$(printf '%s' "$out" | sed 's/\\/\\\\/g; s/"/\\"/g; s/'$'\t''/\\t/g; s/'$'\r''//g' |
    awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }')
  printf '{"injectSteps":[{"ephemeralMessage":"%s"}]}\n' "$esc"
  exit 0
fi
[ "$source" = manual ] && [ -n "${RELOAD_SOURCE:-}" ] && source=$RELOAD_SOURCE

cd "$dir" 2>/dev/null || exit 0
[ -f .orchestrator.json ] || exit 0   # not an orchestrator folder: say nothing

cfg=$(tr -d '\r' < .orchestrator.json)
jget() { printf '%s' "$cfg" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1; }
level=$(jget level); name=$(jget name)

MAX_LINES=${RELOAD_MAX_LINES:-50}
# Antigravity re-injects the block at every user turn: there it is compact (fewer lines,
# no project map check); the rest stays in the files.
compact=0; [ "$source" = "turn start" ] && compact=1
cap() { if [ "$compact" = 1 ]; then echo "$2"; else echo "$1"; fi; }   # cap <full> <compact>

section() { printf '\n## %s\n' "$1"; }

show() { # show <title> <file> [max lines]
  local title=$1 file=$2 max=${3:-$MAX_LINES} n
  section "$title ($file)"
  if [ ! -f "$file" ]; then echo "(missing)"; return; fi
  n=$(tr -d '\r' < "$file" | grep -c '' || true)
  if [ "$n" -eq 0 ]; then echo "(empty)"; return; fi
  tr -d '\r' < "$file" | head -n "$max"
  [ "$n" -gt "$max" ] && echo "… ($((n - max)) more lines in $file)"
  return 0
}

show_last() { # show_last <title> <file> <max>: the most recent lines, with a pointer to the older ones
  local title=$1 file=$2 max=$3 n
  section "$title ($file, last $max lines)"
  if [ ! -f "$file" ]; then echo "(missing)"; return; fi
  n=$(tr -d '\r' < "$file" | grep -c '' || true)
  if [ "$n" -eq 0 ]; then echo "(empty)"; return; fi
  [ "$n" -gt "$max" ] && echo "($((n - max)) older lines: $file)"
  tr -d '\r' < "$file" | tail -n "$max"
  return 0
}

# The configuration: only the keys whose value differs from the template the setup writes
# (templates/orchestrator.example.json), plus level and name always. One line per key.
show_config() {
  local max=$1 defaults="$here/../templates/orchestrator.example.json" out n
  section "Configuration (.orchestrator.json, level, name and the keys that differ from the defaults)"
  if [ -f "$defaults" ] && out=$(set -o pipefail
    awk -f "$here/json-fields.awk" .orchestrator.json 2>/dev/null | tr -d '\r' | awk -F '\t' '
      NR == FNR { seen[$0] = 1; next }
      function leaf(line, path, type, value) {
        key = substr(path, 2); gsub("/", ".", key)
        if (path != "/level" && path != "/name" && (line in seen)) return
        if (type == "string") value = "\"" value "\""
        print key " = " value
      }
      function flush() { if (pend != "") { leaf(pend "\tempty", pend, "", pendv) } pend = "" }
      {
        if (pend != "" && index($1, pend "/") != 1) flush()
        else if (pend != "") pend = ""
        if ($2 == "{" || $2 == "[") { if ($1 != "") { pend = $1; pendv = ($2 == "{" ? "{}" : "[]") }; next }
        leaf($0, $1, $2, $3)
      }
      END { flush() }' <(awk -f "$here/json-fields.awk" "$defaults" 2>/dev/null | tr -d '\r') -); then
    printf '%s\n' "$out" | head -n "$max"
    n=$(printf '%s\n' "$out" | grep -c '')
    [ "$n" -gt "$max" ] && echo "… ($((n - max)) more keys in .orchestrator.json)"
  else
    echo "(.orchestrator.json does not parse, or no template to compare: printed as is)"
    tr -d '\r' < .orchestrator.json | head -n "$max"
  fi
  return 0
}

headers() { # only the ### entries of a file (issues, notes)
  local title=$1 file=$2 out
  section "$title ($file, titles only)"
  [ -f "$file" ] || { echo "(missing)"; return; }
  out=$(tr -d '\r' < "$file" | grep -E '^(## |### )' | head -n "$MAX_LINES")
  [ -n "$out" ] && printf '%s\n' "$out" || echo "(none)"
}

show_focus() {
  # A sub reads its focus from the super's state/focus.md (pile.sh focus); it keeps no copy.
  if [ "$level" = sub ]; then
    section "Focus (pile.sh focus: from the super's state/focus.md)"
    bash "$here/pile.sh" focus . 2>/dev/null || echo "out of focus"
    return 0
  fi
  # The super records open decisions alongside the task in focus (super-bot.md).
  show "Focus" state/focus.md "$(cap 40 10)"
}

# A sub out of focus must not end a turn quietly (roles/sub.md, references/pile.md).
show_routing_rule() {
  [ "$level" = sub ] || return 0
  local done_step='then one `worker_done`'
  if [ -f state/lock.md ] && tr -d '\r' < state/lock.md | grep -Eq '^(- )?Kind: `?agent session'; then
    done_step='then mail it to the super as ordinary mail (`references/communication.md`, "Coming back up"; no `worker_done`, you have no Dispatch)'
  fi
  echo
  printf '%s\n' "Out of focus: a question goes to the pile (\`pile.sh add ... question waiting\`), a finished task as a report, $done_step. Never end a turn idle. Rule: \`roles/sub.md\`, \"Before you ask or report, check the focus\"."
}

show_full_memory() {
  echo
  echo "You are the **$level** orchestrator \`$name\` in \`$(pwd -W 2>/dev/null || pwd)\`. Excerpts of your own files, printed by a hook (the header lists them). The files are the source: write there, never only in the conversation. Your role's flow: \`roles/$level.md\` of the skill."

  show_config "$(cap 60 25)"
  show "Session lock" state/lock.md 20
  show_focus
  show_routing_rule

  if [ "$level" = super ]; then
    section "Pile (scripts/pile.sh count)"
    bash "$here/pile.sh" count . 2>/dev/null || echo "(pile.sh not available)"
  fi

  show "Open tasks" state/tasks.md "$(cap "$MAX_LINES" 20)"
  show "Open sessions" state/sessions.md "$(cap 40 20)"
  [ "$level" = sub ] && show "Prime branches" state/branches.md 30
  headers "Known issues" state/issues.md
  headers "Notes" state/notes.md
  show_last "Lessons" memory/lessons.md 30
  [ "$level" = super ] && show "Contracts map" memory/contracts.md 60

  if [ "$level" = sub ]; then
    show "Context" CONTEXT.md "$(cap 40 20)"
    # Fingerprints: which files of the project map changed since the map was built.
    if [ "$compact" = 1 ]; then :   # checked at session start; not again at every turn
    elif [ -f PROJECT-MAP.md ]; then
      project=$(printf '%s' "$cfg" | tr -d '\n' | sed -n 's/.*"projects"[^]]*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | tr '\\' '/' | sed 's#//*#/#g')
      section "Project map fingerprints"
      if [ -z "$project" ] || [ ! -d "$project" ]; then
        echo "(project path not found: $project)"
      else
        changed=""; checked=0
        while IFS='|' read -r _ file hash _; do
          file=$(echo "$file" | sed 's/^ *//; s/ *$//; s/`//g')
          case "$file" in ''|File|-*|'(none)') continue ;; esac
          checked=$((checked + 1))
          hash=$(printf '%s' "$hash" | sed 's/^ *//; s/ *$//' | tr 'A-F' 'a-f')
          if [ "${#hash}" -lt 12 ] || [[ "$hash" == *[!0123456789abcdef]* ]]; then
            changed="$changed\n- $file: changed (bad hash)"
            continue
          fi
          if [ ! -f "$project/$file" ]; then changed="$changed\n- $file: missing"; continue; fi
          now=$(sha256sum < "$project/$file" | cut -c1-64 | tr 'A-F' 'a-f')   # from stdin: no "\" prefix on Windows paths
          case "$now" in "$hash"*) ;; *) changed="$changed\n- $file: changed" ;; esac
        done < <(tr -d '\r' < PROJECT-MAP.md | awk '
          /^## Fingerprints/ { on = 1; next } /^## / { on = 0 }
          on && /^\|[[:space:]]*`?File`?[[:space:]]*\|/ { tbl = 1; next }   # only the | File | SHA-256 | table (SI-016)
          !/^\|/ { tbl = 0 }
          on && tbl')
        # The tree: a line "Tree: <ref> <sha>" under the heading catches files added or removed (SI-005).
        tree=$(tr -d '\r' < PROJECT-MAP.md | awk '/^## Fingerprints/{on=1;next} /^## /{on=0} on' \
          | sed -n 's/^[-*[:space:]]*Tree:[[:space:]]*`\{0,1\}\([^ `]*\)`\{0,1\}[[:space:]]\{1,\}`\{0,1\}\([0-9a-f]\{7,40\}\).*/\1 \2/p' | head -1)
        treemsg=""
        if [ -n "$tree" ]; then
          ref=${tree%% *}; want=${tree#* }
          have=$(git -C "$project" rev-parse -q --verify "$ref^{tree}" 2>/dev/null)
          if [ -z "$have" ]; then treemsg="- The project's tree at \`$ref\` cannot be read: check the ref in the map."
          else case "$have" in "$want"*) ;; *) treemsg="- The project's tree at \`$ref\` changed since the map (now ${have:0:12}): files were added, removed or changed. List them with \`git -C $project diff --stat $want $have\`, reread the new rule files, docs and tests, then update the map (project-onboarding.md)." ;; esac
          fi
        fi
        if [ "$checked" -eq 0 ] && [ -z "$tree" ]; then echo "(no fingerprints in PROJECT-MAP.md)"
        elif [ -z "$changed" ] && [ -z "$treemsg" ]; then
          if [ "$checked" -eq 0 ]; then echo "The tree at ${tree%% *} is the same: the map is valid."
          else echo "All $checked files unchanged${tree:+, and the tree at ${tree%% *} is the same}: the map is valid."; fi
        else
          [ -n "$changed" ] && printf 'Changed since the map was built: reread only these, then update the map (project-onboarding.md).%b\n' "$changed"
          [ -n "$treemsg" ] && echo "$treemsg"
        fi
      fi
    else
      section "Project map"; echo "(no PROJECT-MAP.md yet: onboarding not done)"
    fi
  fi
}

# Usage limit: what the resume automation runs (usage-limits.md, "Resuming on its own").
# Printed only when the current folder has a queued command or an open checkpoint.
show_usage_limit() {
  limit=""
  resume_state=state/resume
  for q in "$resume_state"/*.queue; do
    [ -s "$q" ] || continue
    p=${q##*/}; p=${p%.queue}
    idf="$resume_state/$p.automation"
    at="no automation: due now"; [ -f "$idf" ] && at="automation at $(cut -d' ' -f2 "$idf")"
    resume_command=$(printf '%q ' bash "$here/resume.sh" "$PWD" --run "$p")
    limit+="- $p: $(grep -c . "$q") queued command(s), $at. When the queue is due, run \`${resume_command% }\`."$'\n'
  done
  # Workers stopped on a limit that never ran `hit` are found by their launch record. The hook makes
  # no Orca call (each one takes about a second and the hook is cut at 10-30 s): it only says how to scan.
  launch_records=$(compgen -G "state/launches/*.argv" | grep -c '' || true)
  if [ "${launch_records:-0}" -gt 0 ]; then
    scan_command=$(printf '%q ' bash "$here/continuation.sh" scan "$PWD")
    limit+="- $launch_records launch record(s): if a worker may have stopped on a limit, run \`${scan_command% }\`."$'\n'
  fi
  checkpoints=$(bash "$here/continuation.sh" show . 2>/dev/null)
  if [ -n "$checkpoints" ]; then
    limit+="Tasks stopped mid-work by a usage limit (state/continuation/):"$'\n'"$checkpoints"$'\n'
    if printf '%s\n' "$checkpoints" | grep -q ', paused (.*wake \(unknown\|failed\)'; then
      wake_command=$(printf '%q ' bash "$here/continuation.sh" wake "$PWD")
      limit+="- A paused task with no scheduled wake: once its limit has reset, run \`${wake_command}<task>\`."$'\n'
    fi
  fi
  if [ -n "$limit" ]; then section "Usage limit"; printf '%s' "$limit"; fi
}

# Health: what the files say is not being kept.
show_health() {
  local lock_id location task checkout
  local -a probe
  section "Health"
  warn=0
  if [ -f state/lock.md ]; then
    lock_id=$(bash "$here/lock.sh" session-owner state/lock.md)
    location=$(pwd -W 2>/dev/null || pwd)
    probe=(bash "$here/session.sh" absent "$location" "$lock_id")
    if command -v timeout >/dev/null 2>&1; then probe=(timeout 4 "${probe[@]}"); fi
    if [ -n "$lock_id" ] && "${probe[@]}" </dev/null >/dev/null 2>&1; then
      printf -- '- Session lock for %s remains after its owner exited.\n' "$lock_id"
      warn=1
    fi
  fi
  if [ -f reports/index.md ] && [ -f reports/sessions-log.md ]; then
    while IFS=$'\t' read -r task checkout; do
      checkout=${checkout#path:}; checkout=${checkout//\\//}
      [ -d "$checkout" ] && [ -f "$checkout/.git" ] || continue
      printf -- '- Finished task %s still has a worktree at %s.\n' "$task" "$checkout"
      warn=1
    done < <(awk -F ' · ' '
      { sub(/\r$/, "") }
      FILENAME == ARGV[1] && /^- / && NF == 3 { status[$2] = $3 }
      FILENAME == ARGV[2] && $2 == "opened" && NF >= 8 && $(NF) ~ /^transcript: / &&
        status[$4] ~ /^(closed|cancelled)([^[:alnum:]]|$)/ && !seen[$4, $(NF-1)]++ {
          printf "%s\t%s\n", $4, $(NF-1)
        }' reports/index.md reports/sessions-log.md)
  fi
  if [ -f reports/decisions.md ]; then
    # Corrections (reports.md): each one must be cited by a signal.
    missing=""
    for id in $(tr -d '\r' < reports/decisions.md | awk -F ' · ' '/^- D-[0-9]+ · / && $NF == "correction" { sub(/^- /, "", $1); print $1 }'); do
      grep -qw -- "$id" memory/signals.md 2>/dev/null || missing="$missing $id"
    done
    if [ -n "$missing" ]; then
      echo "- Corrections by the user with no signal yet:$missing. Write a \`corrected\` signal for each, citing it, and rebuild the lessons."
      warn=1
    fi
    # Every decision entry must say whether it was a correction (reports.md).
    unmarked=""
    for f in reports/tasks/*/decisions.md; do
      [ -f "$f" ] || continue
      unmarked="$unmarked$(tr -d '\r' < "$f" | awk '
        /^### D-[0-9]+ · / { if (id != "" && !seen) printf " %s", id; split($0, p, " · "); id = substr(p[1], 5); seen = 0; next }
        /^- Correction:/ { seen = 1 }
        END { if (id != "" && !seen) printf " %s", id }')"
    done
    if [ -n "$unmarked" ]; then
      echo "- Decisions with no \`Correction\` field:$unmarked. Add whether each one corrected you (reports.md), and record a signal for each correction."
      warn=1
    fi
  fi
  if [ -f memory/signals.md ] && [ -f memory/lessons.md ] && [ memory/signals.md -nt memory/lessons.md ]; then
    echo "- memory/signals.md is newer than memory/lessons.md: rebuild the lessons."; warn=1
  fi
  if [ -s state/pending-records ]; then
    # queued by record.sh --queue and not yet written (a crash, or a flush that left one: see why)
    echo "- $(grep -c . state/pending-records) queued record(s) in state/pending-records: run \`record.sh flush <this folder>\`."; warn=1
  fi
  if [ -d .git ]; then
    # reports/debug.log alone is not a warning: whoever launched this session logs it right after.
    dirty=$(git status --porcelain 2>/dev/null | grep -v -E ' (reports/debug.log|state/pending-records(.d/)?|state/.statusline.cache.*)$' | grep -c '' || true)
    [ "$dirty" -gt 0 ] && { echo "- $dirty uncommitted change(s) in this folder: commit them."; warn=1; }
  fi
  [ "$warn" -eq 0 ] && echo "OK"
}

# The header names exactly the sections that follow, from their own titles (V3-07).
full_command=$(printf 'bash "%s/reload.sh" "%s"' "$here" "$(pwd -W 2>/dev/null || pwd)")
if [ "${#options[@]}" -gt 0 ]; then
  body=$(show_focus; show_routing_rule; show_health; show_usage_limit)
else
  body=$(show_full_memory; show_usage_limit; show_health)
fi
printed=$(printf '%s\n' "$body" | awk -v sub_rule="$([ "$level" = sub ] && echo 1)" '
  /^## / { t = substr($0, 4); sub(/ \(.*/, "", t); s = s (s ? ", " : "") t
           if (t == "Focus" && sub_rule) s = s ", the out-of-focus rule" }
  END { print s }')
if [ "${#options[@]}" -gt 0 ]; then
  echo "# Orchestrator memory, reloaded ($source): summary"
  echo "Printed: $printed. Not printed: everything else (the configuration, the lock, the pile, the tasks, the sessions, the issues, the notes, the lessons, the contracts and the context); for it run the full memory: $full_command"
  printf '%s\n' "$body"
  printf '\nFull memory: %s\n' "$full_command"
else
  echo "# Orchestrator memory, reloaded ($source)"
  echo "Printed: $printed. Long files are cut, and each cut names its file."
  printf '%s\n' "$body"
fi
exit 0
