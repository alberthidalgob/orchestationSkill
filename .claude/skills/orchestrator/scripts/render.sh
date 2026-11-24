#!/usr/bin/env bash
# render.sh <template> <out> [<workspace>]: writes <template> to <out> with the placeholders filled:
#   <skill folder>                 the folder of SKILL.md (parent of this script's folder), forward slashes
#   <bash>                         the absolute path of bash, forward slashes (C:/Program Files/Git/usr/bin/bash.exe)
#   <workspace, forward slashes>   the workspace, when given
# In a .json template the values are JSON-escaped. Exit 1 if a known placeholder is left.
set -eu
[ $# -ge 2 ] && [ $# -le 3 ] || { echo "usage: render.sh <template> <out> [<workspace>]" >&2; exit 2; }
tpl=$1; out=$2; ws=${3:-}
[ -f "$tpl" ] || { echo "render.sh: no template $tpl" >&2; exit 1; }
fwd() { # absolute path with forward slashes
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else p=$1; printf '%s' "${p//\\//}"; fi
}
skill=$(fwd "$(cd "$(dirname "$0")/.." && pwd)")
b=$(command -v bash) || { echo "render.sh: bash not found" >&2; exit 1; }
b=$(fwd "$b")
[ -z "$ws" ] || { ws=$(printf '%s' "$ws" | tr -d '\r'); ws=${ws//\\//}; }
case "$tpl" in *.json) json=1 ;; *) json=0 ;; esac
esc() { # value -> safe as a sed replacement with delimiter |
  local v=$1 bs='\' q='"' amp='&' bar='|'
  if [ "$json" = 1 ]; then v=${v//"$bs"/"$bs$bs"}; v=${v//"$q"/"$bs$q"}; fi
  v=${v//"$bs"/"$bs$bs"}; v=${v//"$amp"/"$bs$amp"}; v=${v//"$bar"/"$bs$bar"}
  printf '%s' "$v"
}
args=(-e "s|<skill folder>|$(esc "$skill")|g" -e "s|<bash>|$(esc "$b")|g")
[ -z "$ws" ] || args+=(-e "s|<workspace, forward slashes>|$(esc "$ws")|g")
tmp=$(mktemp)
tr -d '\r' < "$tpl" | sed "${args[@]}" > "$tmp"
if grep -q -F -e '<skill folder>' -e '<bash>' -e '<workspace, forward slashes>' "$tmp"; then
  rm -f "$tmp"; echo "render.sh: a placeholder is left in $tpl (is the workspace missing?)" >&2; exit 1
fi
mkdir -p "$(dirname "$out")"
cat "$tmp" > "$out"; rm -f "$tmp"
