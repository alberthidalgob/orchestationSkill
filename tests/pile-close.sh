#!/usr/bin/env bash
# Run with bash tests/pile-close.sh. pile.sh close: closes open items in the pile log, and
# names the argument order when the item ID comes before the outcome. Scratch folders, a stubbed Orca.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/bin" "$scratch/tmp"
export TMPDIR="$scratch/tmp"
cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  'orchestration send'|'orchestration reply')
    if [ "${FAIL_MAIL:-0}" = 1 ]; then
      echo '{"ok":false,"error":{"code":"terminal_not_found"}}'
      exit 1
    fi
    echo '{"ok":true,"result":{"messageId":"msg_stub"}}' ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"
export PATH="$scratch/bin:$PATH"

fail() { echo "FAIL: $*" >&2; exit 1; }
pile() { bash "$scripts/pile.sh" "$@"; }
ws="$scratch/my workspace"
mkdir -p "$ws/subs/sub-a"
printf '%s\n' '{"level":"super","name":"super","projects":[]}' > "$ws/.orchestrator.json"
a=$(printf 'first\n' | pile add "$ws/subs/sub-a" t1 report -)
b=$(printf 'second\n' | pile add "$ws/subs/sub-a" t1 question waiting)
snapshot() { (cd "$ws" && find . -type f | sort && find . -type f -exec cat {} +) | cksum; }

# The item ID first: the order is named and nothing changes.
before=$(snapshot)
if err=$(pile close "$ws" "$a" "done" 2>&1); then fail "close accepted the ID first"; fi
[ "$err" = 'pile.sh: the outcome comes before the item IDs: close <workspace> "<outcome>" <item ID>...' ] ||
  fail "wrong message: $err"
[ "$before" = "$(snapshot)" ] || fail "close with the ID first changed the pile"
[ "$(pile list "$ws" | grep -c 'P-')" -eq 2 ] || fail "items closed by the wrong call"

# An unknown ID still says it is not open.
if err=$(pile close "$ws" "done" P-nope-001 2>&1); then fail "close accepted an unknown ID"; fi
[[ "$err" == *'P-nope-001 is not an open item'* ]] || fail "wrong message for an unknown ID: $err"

# The right order closes the items.
pile close "$ws" "answered" "$a" "$b" > /dev/null || fail "close in the right order failed"
grep -q "^- $a · .* · answered$" "$ws/reports/pile-log.md" || fail "no log line for $a"
grep -q "^- $b · .* · answered$" "$ws/reports/pile-log.md" || fail "no log line for $b"
out=$(pile list "$ws"); [[ "$out" != *P-* ]] || fail "items still open after close: $out"

send() {
  local item=$1
  shift
  bash "$scripts/orca.sh" "$ws" --pile-item "$item" "$@" orchestration send \
    --to term_sub --subject answer --body body
}
a=$(printf 'answer me\n' | pile add "$ws/subs/sub-a" t2 question waiting)
b=$(printf 'wait longer\n' | pile add "$ws/subs/sub-a" t2 decision waiting)
if FAIL_MAIL=1 send "$a" > /dev/null 2>&1; then fail 'accepted failed send'; fi
pile list "$ws" | grep -Fq "$a" || fail 'failed send closed the item'
send "$a" > /dev/null
send "$a" > /dev/null
[ "$(grep -cF -- "- $a · " "$ws/reports/pile-log.md")" = 1 ] || fail 'mail did not close the item exactly once'
send "$b" --keep-open > /dev/null
pile list "$ws" | grep -Fq "$b" || fail 'keep-open closed the item'

mkdir -p "$ws/subs/sub-b"
printf '{"level":"sub"}\n' > "$ws/subs/sub-a/.orchestrator.json"
c=$(printf 'another sub\n' | pile add "$ws/subs/sub-b" t2 report -)
d=$(printf 'another task\n' | pile add "$ws/subs/sub-a" t3 report -)
e=$(printf 'finished task report\n' | pile add "$ws/subs/sub-a" t2 report -)
f=$(printf 'still waiting\n' | pile add "$ws/subs/sub-a" t2 question waiting)
bash "$scripts/record.sh" --no-commit task "$ws/subs/sub-a" t2 closed > /dev/null
pile close-task "$ws/subs/sub-a" t2
[ ! -e "$ws/subs/sub-a/reports/pile-log.md" ] || fail 'sub task close wrote a closure log'
out=$(pile list "$ws")
for id in "$b" "$c" "$d" "$e" "$f"; do
  grep -Fq "$id" <<< "$out" || fail "sub task close hid $id"
done
bash "$scripts/record.sh" --no-commit task "$ws" t2 closed > /dev/null
out=$(pile list "$ws")
[[ "$out" == "$d · "* && "$out" != *$'\n'* ]] || fail "super task close has wrong scope: $out"

echo "pile close ok"
