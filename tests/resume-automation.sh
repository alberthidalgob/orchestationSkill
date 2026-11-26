#!/usr/bin/env bash
# Run with bash tests/resume-automation.sh. All Orca calls use the scratch stub.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export PATH="$scratch/bin:$PATH" TMPDIR="$scratch/tmp"
export CALLS="$scratch/calls" CREATE_ARGS="$scratch/create-args"
export REQUEST_ID=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
export NEW_ID=bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb
old_id=cccccccc-cccc-cccc-cccc-cccccccccccc
gone_id=dddddddd-dddd-dddd-dddd-dddddddddddd
earlier=2090-01-01T00:00:00Z
later=2090-01-02T00:00:00Z
mkdir -p "$scratch/bin" "$TMPDIR"

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  'automations list')
    printf '%s\n' 'list' >> "$CALLS"
    if [ "${LIST_FAIL:-}" = rejected ]; then
      echo '{"ok":false,"result":{"ok":true,"automations":[],"items":[],"orphanCount":0}}'
      exit 0
    fi
    printf '%s' '{"ok":true,"result":{"automations":['
    separator=
    for item in "$STUB_STATE"/*.json; do
      [ -f "$item" ] || continue
      printf '%s' "$separator"
      cat "$item"
      separator=,
    done
    printf '%s\n' '],"items":[],"orphanCount":0}}'
    if [ "${LIST_FAIL:-}" = exit ]; then exit 1; fi ;;
  'automations create')
    printf '%s\n' create >> "$CALLS"
    printf '%s\n' "$@" > "$CREATE_ARGS"
    shift 2
    while [ "$#" -gt 1 ]; do
      if [ "$1" = --name ]; then name=$2; break; fi
      shift
    done
    if [ -n "${NO_CREATE_ID:-}" ]; then
      printf '{"ok":true,"id":"%s","result":{"id":"%s","automation":{"settings":{"id":"%s"}}}}\n' "$REQUEST_ID" "$NEW_ID" "$NEW_ID"
      exit 0
    fi
    printf '{"id":"%s","name":"%s"}\n' "$NEW_ID" "$name" > "$STUB_STATE/$NEW_ID.json"
    # The request and other fields can carry IDs before the direct automation field.
    printf '{\r\n "id": "%s",\r\n "ok": true,\r\n "result": {\r\n' "$REQUEST_ID"
    printf '  "metadata": {"id": "%s", "automation": {"id": "%s"}},\r\n' "$REQUEST_ID" "$REQUEST_ID"
    printf '  "automation": {"name": "%s", "prompt": "\\"id\\": \\"%s\\"", "id": "%s"}\r\n }\r\n}\r\n' "$name" "$REQUEST_ID" "$NEW_ID" ;;
  'automations remove')
    printf 'remove %s\n' "$3" >> "$CALLS"
    if [ -n "${REMOVE_FAIL:-}" ]; then
      printf '{"ok":true,"result":{"removed":false,"id":"%s"}}\n' "$3"
    else
      rm -f "$STUB_STATE/$3.json"
      printf '{"ok":true,"result":{"removed":true,"id":"%s"}}\n' "$3"
    fi ;;
  *) exit 99 ;;
esac
EOF
chmod +x "$scratch/bin/orca"

fail() { echo "FAIL: $*" >&2; exit 1; }
workspace() {
  ws="$scratch/$1 workspace"
  export STUB_STATE="$scratch/$1 automations"
  mkdir -p "$ws/state/resume" "$STUB_STATE"
  printf '%s\n' '{"level":"super","bot":"test bot"}' > "$ws/.orchestrator.json"
  receipt="$ws/state/resume/claude.automation"
  orphans="$ws/state/resume/claude.orphans"
  : > "$CALLS"
  : > "$CREATE_ARGS"
}
schedule() { bash "$scripts/resume.sh" "$ws" "$@"; }
expect_failed_schedule() {
  local rc=0
  out=$(schedule "$1") || rc=$?
  [ "$rc" = 1 ] || fail "expected exit 1, got $rc"
  grep -Fxq "reset-at: $1 (not queued)" <<< "$out" || fail "missing unscheduled reset"
  if grep -q '^resume-at:' <<< "$out"; then fail "failed schedule printed resume-at"; fi
}
expect_calls() {
  printf '%s\n' "$@" | cmp -s - "$CALLS" || fail "unexpected Orca calls: $(cat "$CALLS")"
}
argument() {
  grep -Fxq -- "$1" "$CREATE_ARGS" || fail "missing argument $1"
}
listed() { printf '{"id":"%s","name":"%s","prompt":"%s"}\n' "$1" "$2" "${3:-}" > "$STUB_STATE/$1.json"; }
canon() { (cd "$1" && (pwd -W 2>/dev/null || pwd)); }
digest_of() { printf %s "$1" | cksum | awk '{ printf "%08x", $1 }'; }

# T11: require both a successful exit and ok: true at the top level.
for failure in exit rejected; do
  workspace "list $failure"
  LIST_FAIL=$failure expect_failed_schedule "$earlier"
  expect_calls list
  [ ! -e "$receipt" ] || fail "failed list wrote a receipt"
done

# T12: keep a failed removal in the orphan file and still make the earlier wake.
workspace replace
listed "$old_id" "orchestrator-resume ${ws##*/} claude"
printf '%s %s\r\n' "$old_id" "$later" > "$receipt"
REMOVE_FAIL=1 schedule "$earlier" > "$scratch/out"
expect_calls list "remove $old_id" create
grep -Fxq "$old_id" "$orphans" || fail "failed removal was not recorded"
grep -Fxq "$NEW_ID $earlier" "$receipt" || fail "replacement was not saved"
printf '%s\n' "$gone_id" >> "$orphans"
: > "$CALLS"
out=$(schedule "$later")
expect_calls list "remove $old_id"
[ ! -e "$orphans" ] || fail "removed and gone orphans were not cleared"
grep -Fxq "resume-at: $earlier" <<< "$out" || fail "retry changed the earlier wake"

# A legacy name still matches the saved ID. Keep its earlier time without changing Orca.
workspace keep
listed "$old_id" 'legacy resume name'
printf '%s %s\n' "$old_id" "$earlier" > "$receipt"
out=$(schedule "$later")
expect_calls list
grep -Fxq "resume-at: $earlier" <<< "$out" || fail "did not keep the earlier wake"

workspace missing-receipt
listed "$old_id" "orchestrator-resume ${ws##*/} claude $(digest_of "$(canon "$ws")")"
schedule "$earlier" > "$scratch/out"
expect_calls list "remove $old_id" create

# T13: a nested automation ID wins over all request and metadata IDs.
workspace bot
out=$(schedule "$earlier")
expect_calls list create
grep -Fxq "$NEW_ID $earlier" "$receipt" || fail "saved the wrong ID"
grep -Fxq "resume-automation: $NEW_ID" <<< "$out" || fail "printed the wrong ID"
for arg in --bot 'test bot' --runs-in chat --once --by "$earlier"; do argument "$arg"; done

workspace missing-id
NO_CREATE_ID=1 expect_failed_schedule "$earlier"
expect_calls list create
[ ! -e "$receipt" ] || fail "a response with no automation ID wrote a receipt"

# A sub inherits the super's config for the sub role and wakes in its own workspace.
workspace sub
printf '%s\n' '{"level":"super","bot":"super bot","agents":{"sub":{"agent":"codex","tier":"strong"}},"tiers":{"codex":{"strong":{"model":"test-model","effort":"high"}}}}' > "$ws/.orchestrator.json"
owner="$ws/subs/x"
mkdir -p "$owner"
printf '%s\n' '{"level":"sub"}' > "$owner/.orchestrator.json"
native_owner=$(cd "$owner" && (pwd -W 2>/dev/null || pwd))
bash "$scripts/resume.sh" "$owner" --provider codex "$earlier" > "$scratch/out"
expect_calls list create
for arg in "orchestrator-resume x codex $(digest_of "$native_owner")" --provider codex --workspace "path:$native_owner" \
  --workspace-mode existing --trigger '--extra-agent-args=--model test-model --effort high'; do
  argument "$arg"
done
if grep -Fxq -- --reuse-session "$CREATE_ARGS"; then fail "a modeled tier combined extra agent args with --reuse-session"; fi
argument "This session only runs: bash \"$(cd "$scripts" && (pwd -W 2>/dev/null || pwd))/resume.sh\" \"$native_owner\" --run codex. A replay can take several minutes: run the command in the background or with a 10-minute timeout, and wait for it to finish before ending the turn. It does not take the folder's session lock, does no other work, and ends its turn after the command."
if grep -Exq -- '--bot|--precheck' "$CREATE_ARGS"; then fail "sub used a bot or a precheck"; fi

# Model-free tiers use the agent's default. Orca's effort flag requires a model.
workspace model-free
printf '%s\n' '{"level":"super","agents":{"super":{"agent":"codex","tier":"light"}},"tiers":{"codex":{"light":{"effort":"low"}}}}' > "$ws/.orchestrator.json"
out=$(schedule "$earlier")
expect_calls list create
argument codex
if grep -q '^--extra-agent-args' "$CREATE_ARGS"; then fail 'model-free tier passed model or effort'; fi
argument --reuse-session
grep -Fxq "resume-automation: $NEW_ID" <<< "$out" || fail 'model-free tier did not schedule an automation'

# FA-04: same folder name and provider in two places, one shared global inventory.
shared="$scratch/shared automations"; mkdir -p "$shared"
ownerA="$scratch/a/owner"; ownerB="$scratch/b/owner"
for o in "$ownerA" "$ownerB"; do
  mkdir -p "$o/state/resume"; printf '%s\n' '{"level":"super","bot":"test bot"}' > "$o/.orchestrator.json"
done
export STUB_STATE="$shared"; : > "$CALLS"
bash "$scripts/resume.sh" "$ownerA" "$earlier" > "$scratch/out"
idA=$(sed -n 's/^resume-automation: //p' "$scratch/out")
[ -f "$shared/$idA.json" ] || fail "A was not created"
cp "$shared/$idA.json" "$scratch/a.json"; rm -f "$shared/$idA.json"
printf '{"id":"%s","name":"%s"}\n' "$idA" "$(sed -n 's/.*"name":"\([^"]*\)".*/\1/p' "$scratch/a.json")" > "$shared/$idA.json"
: > "$CALLS"
NEW_ID=eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee bash "$scripts/resume.sh" "$ownerB" "$earlier" > "$scratch/out"
expect_calls list create
[ -f "$shared/$idA.json" ] || fail "scheduling B removed A's automation"
grep -Fxq "$idA $earlier" "$ownerA/state/resume/claude.automation" || fail "A's receipt changed"
nameA=$(sed -n 's/.*"name":"\([^"]*\)".*/\1/p' "$shared/$idA.json")
nameB=$(sed -n 's/.*"name":"\([^"]*\)".*/\1/p' "$shared/eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee.json")
[ -n "$nameA" ] && [ "$nameA" != "$nameB" ] || fail "names collide: $nameA / $nameB"
# A legacy name from another owner is not ours; one whose prompt names this folder is.
nB=$(canon "$ownerB")
listed "$old_id" "orchestrator-resume owner claude" "run bash \\\"/s/resume.sh\\\" \\\"/elsewhere/owner\\\" --run claude."
rm -f "$ownerB/state/resume/claude.automation"; : > "$CALLS"
NEW_ID=ffffffff-ffff-ffff-ffff-ffffffffffff bash "$scripts/resume.sh" "$ownerB" "$earlier" > /dev/null
[ -f "$shared/$old_id.json" ] || fail "a foreign legacy automation was removed"
listed "$gone_id" "orchestrator-resume owner claude" "run bash \\\"/s/resume.sh\\\" \\\"$nB\\\" --run claude."
rm -f "$ownerB/state/resume/claude.automation"
NEW_ID=eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee bash "$scripts/resume.sh" "$ownerB" "$earlier" > /dev/null
[ ! -f "$shared/$gone_id.json" ] || fail "our own legacy automation was kept"

# FF-4: a time in the past is moved to a whole minute at least a minute ahead.
workspace past
printf '%s\n' '{"level":"super"}' > "$ws/.orchestrator.json"
before=$(date +%s)
out=$(schedule 2000-01-01T00:00:00Z)
iso=$(sed -n 's/^resume-at: //p' <<< "$out")
at=$(date -u -d "$iso" +%s)
[ $((at % 60)) = 0 ] || fail "wake is not on a whole minute: $iso"
[ "$at" -ge $((before + 120)) ] || fail "wake is less than 120 s ahead: $iso"
cron=$(grep -E '^[0-9]+ [0-9]+ [0-9]+ [0-9]+ \*$' "$CREATE_ARGS") || fail "no cron trigger"
[ "$(awk '{print $1+0}' <<< "$cron")" = "$(date -u -d "$iso" +%M | sed 's/^0//; s/^$/0/')" ] || fail "cron minute differs from receipt"

if grep -n Sigue "$scripts/resume.sh" "$scripts/reload.sh"; then fail "old prompt still present"; fi
echo 'Resume automation tests passed'
