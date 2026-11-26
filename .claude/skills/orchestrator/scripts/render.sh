#!/usr/bin/env bash
# render.sh <template> <out> [<workspace>]: writes <template> to <out> with the placeholders filled:
#   <skill folder>                 the folder of SKILL.md (parent of this script's folder), forward slashes
#   <bash>                         the absolute path of bash, forward slashes
#   <windows bash>                 Git Bash for Windows commands
#   <workspace, forward slashes>   the workspace, when given
#   <workspace, only for a super bot>  a quoted workspace argument, omitted for a sub
# In a .json template the values are JSON-escaped. Exit 1 if a known placeholder is left.
set -eu
[ $# -ge 2 ] && [ $# -le 3 ] || { echo "usage: render.sh <template> <out> [<workspace>]" >&2; exit 2; }
tpl=$1; out=$2; ws=${3:-}
[ -f "$tpl" ] || { echo "render.sh: no template $tpl" >&2; exit 1; }
skill=$(cd "$(dirname "$0")/.." && { cygpath -m "$PWD" 2>/dev/null || pwd -W 2>/dev/null || pwd; })
bash_path=$(command -v bash) || { echo "render.sh: bash not found" >&2; exit 1; }
if windows_bash=$(cygpath -w "$bash_path" 2>/dev/null) && [ -n "$windows_bash" ]; then
  windows_bash=${windows_bash%$'\r'}
  windows_bash=${windows_bash//\\//}
  bash_path=$windows_bash
else
  windows_bash='C:/Program Files/Git/usr/bin/bash.exe'
  case $OSTYPE in msys*|cygwin*) bash_path=$windows_bash ;; esac
fi
[ -z "$ws" ] || { ws=$(printf '%s' "$ws" | tr -d '\r'); ws=${ws//\\//}; }
case "$tpl" in *.json) json=1 ;; *) json=0 ;; esac
esc() { # value -> safe as a sed replacement with delimiter |
  local v=$1 bs='\' q='"' amp='&' bar='|'
  if [ "$json" = 1 ]; then v=${v//"$bs"/"$bs$bs"}; v=${v//"$q"/"$bs$q"}; fi
  v=${v//"$bs"/"$bs$bs"}; v=${v//"$amp"/"$bs$amp"}; v=${v//"$bar"/"$bs$bar"}
  printf '%s' "$v"
}
args=(-e "s|<skill folder>|$(esc "$skill")|g" -e "s|<bash>|$(esc "$bash_path")|g"
  -e "s|<windows bash>|$(esc "$windows_bash")|g")
ws_arg=
if [ -n "$ws" ]; then
  args+=(-e "s|<workspace, forward slashes>|$(esc "$ws")|g")
  ws_arg=" $(esc "\"$ws\"")"
fi
args+=(-e "s| <workspace, only for a super bot>|$ws_arg|g")
tmp=$(mktemp)
tr -d '\r' < "$tpl" | sed "${args[@]}" > "$tmp"
if grep -q -F -e '<skill folder>' -e '<bash>' -e '<windows bash>' -e '<workspace,' "$tmp"; then
  rm -f "$tmp"; echo "render.sh: a placeholder is left in $tpl (is the workspace missing?)" >&2; exit 1
fi
mkdir -p "$(dirname "$out")"
cat "$tmp" > "$out"; rm -f "$tmp"
