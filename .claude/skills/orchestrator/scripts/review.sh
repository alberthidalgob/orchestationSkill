#!/usr/bin/env bash
# review.sh: whether a phase gets an external review (references/sdd-cycle.md, "Review").
#
#   review.sh <sub folder> <phase>      prints "on" or "off: <why>"; exit 0 on, 1 off
#
# The sub runs it before each phase, so a change takes effect without a restart.
# The "review" block: { "enabled": true|false, "phases": [...] }.
#   enabled  the sub's own .orchestrator.json wins if it sets it; otherwise the super's
#            (the nearest "level": "super" above the sub); otherwise on.
#   phases   the sub's own list, otherwise the super's, otherwise spec and code.
#            An empty list is off too.
# Only bash, tr, grep, sed.

[ $# -eq 2 ] || { echo "usage: review.sh <sub folder> <phase>" >&2; exit 2; }
dir=$(printf '%s' "$1" | tr '\\' '/'); phase=$2

block() { [ -f "$1" ] && tr -d '\r\n' < "$1" | grep -o '"review" *: *{[^}]*}' | head -1; }
enabled() { printf '%s' "$1" | grep -o '"enabled" *: *[a-z]*' | sed 's/.*: *//'; }
phases() { printf '%s' "$1" | grep -o '"phases" *: *\[[^]]*\]' | sed 's/.*\[//; s/\]$//' | tr -d '" '; }

own=$(block "$dir/.orchestrator.json")
sup=""; d=$(dirname "$dir")
while [ -n "$d" ] && [ "$d" != "/" ] && [ "$d" != "." ]; do
  if [ -f "$d/.orchestrator.json" ] && tr -d '\r\n' < "$d/.orchestrator.json" | grep -q '"level" *: *"super"'; then sup=$(block "$d/.orchestrator.json"); break; fi
  p=$(dirname "$d"); [ "$p" = "$d" ] && break; d=$p
done

e=$(enabled "$own"); from=sub
[ -n "$e" ] || { e=$(enabled "$sup"); from=super; }
[ "$e" = false ] && { echo "off: review.enabled is false in the $from's .orchestrator.json"; exit 1; }

if printf '%s' "$own" | grep -q '"phases"'; then list=$(phases "$own"); from=sub
elif printf '%s' "$sup" | grep -q '"phases"'; then list=$(phases "$sup"); from=super
else list="spec,code"; from=default; fi
[ -n "$list" ] || { echo "off: review.phases is empty in the $from's .orchestrator.json"; exit 1; }
case ",$list," in *",$phase,"*) echo "on"; exit 0 ;; esac
echo "off: $phase is not in review.phases ($list, $from)"; exit 1
