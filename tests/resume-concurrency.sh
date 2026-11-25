#!/usr/bin/env bash
# Run with bash tests/resume-concurrency.sh. Parallel resume.sh calls against a stub Orca:
# every queued line survives, once each, and one automation is left, at the earliest wake.
set -eu
scripts=$(cd "$(dirname "$0")/../.claude/skills/orchestrator/scripts" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/bin" "$scratch/tmp" "$scratch/state"
export PATH="$scratch/bin:$PATH" TMPDIR="$scratch/tmp" STUB_STATE="$scratch/state" CALLS="$scratch/calls"
fail() { echo "FAIL: $*" >&2; exit 1; }

cat > "$scratch/bin/orca" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  'automations list')
    printf '%s' '{"ok":true,"result":{"automations":['
    separator=
    for item in "$STUB_STATE"/*.json; do
      [ -f "$item" ] || continue
      printf '%s' "$separator"; cat "$item"; separator=,
    done
    printf '%s\n' '],"items":[],"orphanCount":0}}' ;;
  'automations create')
    printf '%s\n' create >> "$CALLS"
    id=$(printf '%08x-0000-0000-0000-%012x' "$$" "$RANDOM")
    shift 2
    while [ "$#" -gt 1 ]; do
      case "$1" in --name) name=$2 ;; --prompt) prompt=$2 ;; esac
      shift
    done
    printf '{"id":"%s","name":"%s","prompt":"%s","enabled":true}' \
      "$id" "$name" "${prompt//\"/\\\"}" > "$STUB_STATE/$id.json"
    printf '{"ok":true,"result":{"automation":{"id":"%s"}}}\n' "$id" ;;
  'automations delete'|'automations remove')
    for item; do rm -f "$STUB_STATE/$item.json"; done
    echo '{"ok":true}' ;;
  *) echo '{"ok":true,"result":{}}' ;;
esac
EOF
chmod +x "$scratch/bin/orca"

n=8
# run <name> <time for call i>...: n parallel calls, each queueing a distinct launch line.
run() {
  local ws="$scratch/$1" i; shift
  mkdir -p "$ws"
  printf '{"level":"super"}\n' > "$ws/.orchestrator.json"
  rm -f "$STUB_STATE"/*.json
  for i in $(seq 1 "$n"); do
    bash "$scripts/resume.sh" "$ws" --provider claude "${@:$(( (i - 1) % $# + 1 )):1}" \
      bash "$scripts/launch.sh" "$ws" --agent claude --task-title "T-$i" > "$ws/out$i" 2>&1 &
  done
  wait
  queue="$ws/state/resume/claude.queue"
  [ "$(grep -c . "$queue")" = "$n" ] || fail "$ws: $(grep -c . "$queue") of $n queued lines"
  [ "$(sort -u "$queue" | grep -c .)" = "$n" ] || fail "$ws: duplicate queued lines"
  left=$(ls "$STUB_STATE" | grep -c '\.json$' || true)
  [ "$left" = 1 ] || fail "$ws: $left automations left"
  survivor=$(ls "$STUB_STATE" | sed 's/\.json$//')
  read -r recorded _ < "$ws/state/resume/claude.automation"
  [ "$recorded" = "$survivor" ] \
    || fail "$ws: the recorded automation is not the one left"
}

run same 2090-01-01T00:00:00Z
echo "same time: $n lines, 1 automation"

run mixed 2090-01-03T00:00:00Z 2090-01-01T00:00:00Z 2090-01-02T00:00:00Z
# The survivor must be one created or kept for the earliest wake.
found=0
for out in "$scratch/mixed"/out*; do
  grep -Fxq 'resume-at: 2090-01-01T00:00:00Z' "$out" || continue
  grep -Eq "^resume-automation: $survivor( \(kept\))?$" "$out" && found=1
done
[ "$found" = 1 ] || fail "the automation left is not the earliest wake's"
echo "mixed times: $n lines, 1 automation at the earliest wake"
