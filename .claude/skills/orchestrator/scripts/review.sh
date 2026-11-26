#!/usr/bin/env bash
# review.sh: whether a phase gets an external review (references/review-switch.md).
#
#   review.sh <sub folder> <phase>      prints "on" or "off: <why>"; exit 0 on, 1 off
#
# The sub runs it before each phase, so a change takes effect without a restart.
# The top-level "review" block: { "enabled": true|false, "phases": [...] }. It is read
# with json-fields.awk by complete path (/review/enabled, /review/phases/<n>), so a
# nested "agents.review" is never taken for it.
#   enabled  the sub's own .orchestrator.json wins if it sets it; otherwise the super's
#            (the nearest "level": "super" above the sub); otherwise on.
#   phases   the sub's own list, otherwise the super's, otherwise spec and code.
#            An explicit empty list is off too.
# Only bash, awk (json-fields.awk), tr, grep, sed.

[ $# -eq 2 ] || { echo "usage: review.sh <sub folder> <phase>" >&2; exit 2; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
folder=${1//\\//}; folder=${folder%$'\r'}; phase=$2
dir=$(CDPATH= cd -- "$folder" 2>/dev/null && pwd) || { echo "review.sh: folder not found: $folder" >&2; exit 1; }
tab=$(printf '\t')

# fields <file>: the tab-separated path/type/value rows, empty when missing or invalid.
fields() { [ -f "$1" ] && awk -f "$here/json-fields.awk" "$1" 2>/dev/null | tr -d '\r'; }
enabled() { printf '%s\n' "$1" | sed -n "s|^/review/enabled${tab}literal${tab}||p" | head -1; }
has_phases() { printf '%s\n' "$1" | grep -q "^/review/phases${tab}\[${tab}"; }
phases() { printf '%s\n' "$1" | sed -n "s|^/review/phases/[0-9]*${tab}string${tab}||p" | tr '\n' ',' | sed 's/,$//'; }

own=$(fields "$dir/.orchestrator.json")
sup=""; d=$(dirname "$dir")
while [ -n "$d" ] && [ "$d" != "/" ] && [ "$d" != "." ]; do
  if [ -f "$d/.orchestrator.json" ]; then
    f=$(fields "$d/.orchestrator.json")
    if printf '%s\n' "$f" | grep -q "^/level${tab}string${tab}super\$"; then sup=$f; break; fi
  fi
  p=$(dirname "$d"); [ "$p" = "$d" ] && break; d=$p
done

e=$(enabled "$own"); from=sub
[ -n "$e" ] || { e=$(enabled "$sup"); from=super; }
[ "$e" = false ] && { echo "off: review.enabled is false in the $from's .orchestrator.json"; exit 1; }

if has_phases "$own"; then list=$(phases "$own"); from=sub
elif has_phases "$sup"; then list=$(phases "$sup"); from=super
else list="spec,code"; from=default; fi
[ -n "$list" ] || { echo "off: review.phases is empty in the $from's .orchestrator.json"; exit 1; }
case ",$list," in *",$phase,"*) echo "on"; exit 0 ;; esac
echo "off: $phase is not in review.phases ($list, $from)"; exit 1
