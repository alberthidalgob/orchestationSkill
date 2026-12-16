#!/usr/bin/env bash
# conversation.sh <agent> <native folder> <terminal> <start epoch>
here=$(cd "$(dirname "$0")" && pwd)
[ "$#" = 4 ] || exit 2
if command -v node >/dev/null 2>&1; then
  id=$(node --no-warnings "$here/conversation.js" "$@" 2>/dev/null) || id=
  id=${id//$'\r'/}
  if [[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then printf '%s\n' "$id"; exit 0; fi
fi

[ "$1" = claude ] && [[ "$4" =~ ^[1-9][0-9]*$ ]] || exit 1
slug=$(printf '%s' "$2" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')
base=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
base=${base//$'\r'/}; base=${base//\\//}
since=$(date -u -d "@$4" +%Y-%m-%dT%H:%M:%S 2>/dev/null ||
  date -u -r "$4" +%Y-%m-%dT%H:%M:%S 2>/dev/null) || exit 1
found=
for file in "$base/projects/$slug/"*.jsonl; do
  [ -f "$file" ] || continue
  name=${file##*/}; name=${name%.jsonl}
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || continue
  while IFS= read -r line; do
    [[ "$line" == *'"cwd"'* && "$line" == *'"sessionId"'* && "$line" == *'"timestamp"'* ]] || continue
    values=$(awk -f "$here/json-fields.awk" <<< "$line" 2>/dev/null) || continue
    timestamp=$(awk -F '\t' '$1 == "/timestamp" && $2 == "string" { print $3 }' <<< "$values")
    session=$(awk -F '\t' '$1 == "/sessionId" && $2 == "string" { print $3 }' <<< "$values")
    cwd=$(awk -F '\t' '$1 == "/cwd" && $2 == "string" { print $3 }' <<< "$values")
    cwd=${cwd//\\\\//}
    [ "$session" = "$name" ] && [ -n "$cwd" ] || continue
    if [ "$cwd" = "$2" ] && [[ "${timestamp:0:19}" == "$since" || "${timestamp:0:19}" > "$since" ]]; then
      [ -z "$found" ] || exit 1
      found=$name
    fi
    break
  done < "$file"
done
[ -n "$found" ] && printf '%s\n' "$found"
