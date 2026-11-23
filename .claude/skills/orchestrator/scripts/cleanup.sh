#!/usr/bin/env bash
# cleanup.sh: review a sub's finished work at a task boundary (roles/sub.md).
#
#   cleanup.sh <folder> [--apply]
#
# Dry run by default. Apply uses reviewed local worker identities, no force,
# and never removes files with changes or branches with unmerged commits.

set -euo pipefail
die() { printf 'cleanup.sh: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 1 ] || { [ "$#" -eq 2 ] && [ "$2" = --apply ]; } ||
  die "usage: cleanup.sh <folder> [--apply]"
apply=${2:-}
folder=$(cd "$1" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
safe=(); approval=(); releases=(); worktrees=(); sessions=(); tasks=()

json_fields() { awk -f "$here/json-fields.awk"; }

read_orca() {
  local answer fields
  answer=$(MSYS_NO_PATHCONV=1 orca "$@" --environment local --json) || return
  fields=$(printf '%s\n' "$answer" | json_fields) || return
  [ "$(field "$fields" /ok)" = true ] || die "Orca did not confirm $*"
  printf '%s\n' "$fields"
}
change_orca() { bash "$here/orca.sh" "$folder" "$@" --environment local; }

field() { printf '%s\n' "$1" | awk -F '\t' -v path="$2" '$1 == path { print $3 }'; }
# Orca encodes Windows separators as pairs of backslashes. Refuse other escapes
# in filesystem paths, since interpreting them as a different path is unsafe.
local_path() {
  local path
  path=$(printf '%s\n' "$1" | sed 's/\\\\/\//g; s/\\\//\//g')
  [[ "$path" != *\\* && "$path" != *\"* ]] || return 1
  printf '%s\n' "$path"
}

worker_inventory() {
  local cursor='' page args
  while :; do
    args=()
    [ -z "$cursor" ] || args+=(--cursor "$cursor")
    page=$(read_orca orchestration worker-list --limit 100 "${args[@]}") || return
    printf '%s\n' "$page" | awk -F '\t' '
      $1 ~ /^\/result\/workers\/[0-9]+\/(dispatchId|terminal|terminalState|state|liveness|workspace|host)$/ {
        split($1, p, "/"); rows[p[4],p[5]] = $3; seen[p[4]] = 1
      }
      END { for (i in seen) printf "%s|%s|%s|%s|%s|%s|%s\n",
        rows[i,"dispatchId"], rows[i,"terminal"], rows[i,"terminalState"], rows[i,"state"],
        rows[i,"liveness"], rows[i,"workspace"], rows[i,"host"] }'
    cursor=$(field "$page" /result/nextCursor)
    case "$cursor" in ''|null) break ;; esac
    [[ "$cursor" =~ ^[a-zA-Z0-9_=/+-]+$ ]] || die "unsupported worker cursor"
  done
}

session_row() {
  [ -f "$folder/state/sessions.md" ] || return 0
  awk -F '|' -v id="$1" '{ split($2, h, " ") } h[1] == id { print h[1] }' "$folder/state/sessions.md"
}
recorded_worker() {
  [ -n "$(session_row "$1")" ] || [ -n "$(session_row "$2")" ] ||
    { [ -f "$folder/reports/sessions-log.md" ] && awk -F ' · ' -v dispatch="$1" -v terminal="$2" '
      $2 == "opened" && ($3 == dispatch || $3 == terminal) { found = 1 }
      END { exit !found }' "$folder/reports/sessions-log.md"; }
}

no_live_sessions() {
  local terminals agents
  terminals=$(read_orca terminal list --worktree "path:$1") || return 1
  [ "$(field "$terminals" /result/truncated)" = false ] &&
    [ "$(field "$terminals" /result/totalCount)" = 0 ] || return 1
  agents=$(read_orca agent list --worktree "path:$1") || return 1
  [ "$(field "$agents" /result/truncated)" = false ] || return 1
  ! printf '%s\n' "$agents" | awk -F '\t' '
    $1 ~ /^\/result\/agents\/[0-9]+$/ { split($1, p, "/"); seen[p[4]] = 1 }
    $1 ~ /^\/result\/agents\/[0-9]+\/state$/ { split($1, p, "/"); state[p[4]] = $3 }
    END { for (i in seen) if (state[i] != "done") exit 0; exit 1 }'
}

integration_ref() {
  local ref
  if ref=$(git -C "$1" symbolic-ref -q refs/remotes/origin/HEAD); then
    printf '%s\n' "$ref"
  elif git -C "$1" show-ref --verify --quiet refs/heads/main; then
    printf '%s\n' refs/heads/main
  elif git -C "$1" show-ref --verify --quiet refs/heads/master; then
    printf '%s\n' refs/heads/master
  else
    return 1
  fi
}

review_worktree() {
  local path=$1 ref=$2 repo=$3 workers=$4
  local changes commit base branch workspace
  workspace=$(printf '%s\n' "$workers" | awk -F '|' -v path="$path" '
    $6 == path { seen = 1; if ($3 != "released" || $5 != "exited") busy = 1 }
    END { if (seen && !busy) print path }')
  [ -n "$workspace" ] || return 0
  [[ "$ref" == refs/heads/* ]] || return 0
  branch=${ref#refs/heads/}
  changes=$(git -C "$path" status --porcelain=v1 --untracked-files=all --ignored --ignore-submodules=none)
  if [ -n "$changes" ]; then
    approval+=("worktree $path and its changed or extra files"$'\n'"$changes")
  fi
  commit=$(git -C "$repo" rev-parse --verify "$ref")
  if ! base=$(integration_ref "$repo") || ! git -C "$repo" merge-base --is-ancestor "$commit" "$base"; then
    approval+=("unmerged branch $branch in $repo (worktree $path)")
    return 0
  fi
  [ -z "$changes" ] && no_live_sessions "$path" || return 0
  safe+=("finished worktree $path")
  if [[ "$branch" != main && "$branch" != master && "$base" != */"$branch" ]] &&
      [ -z "$(git -C "$repo" for-each-ref --format='%(upstream)' "$ref")" ] &&
      git -C "$repo" merge-base --is-ancestor "$commit" HEAD; then
    safe+=("merged branch $branch in $repo")
  else
    branch=''
  fi
  worktrees+=("$path" "$repo" "$ref" "$commit" "$base" "$branch")
}

review_project() {
  local repo=$1 paths entry path='' ref='' main=1
  paths=$(git -C "$repo" worktree list --porcelain -z | tr '\0' '\n')
  while IFS= read -r entry; do
    case "$entry" in
      'worktree '*) path=${entry#worktree } ;;
      'branch '*) ref=${entry#branch } ;;
      '')
        if [ "$main" -eq 0 ] && [ -n "$path" ] &&
          printf '%s\n' "$owned_paths" | grep -Fxq -- "$path"; then
          review_worktree "$path" "$ref" "$repo" "$workers"
        fi
        main=0; path=''; ref=''
        ;;
    esac
  done <<< "$paths"$'\n'
}

config=$(json_fields < "$folder/.orchestrator.json")
[ "$(field "$config" /level)" = sub ] || die "expected a sub's .orchestrator.json"
if [ -s "$folder/state/pending-records" ]; then die "flush records before cleanup"; fi
workers=$(worker_inventory)
original_workers=$workers
owned_paths=''
normalized_workers=''
while IFS='|' read -r dispatch terminal terminal_state state liveness workspace host; do
  [[ "$host" == local && "$dispatch" =~ ^ctx_[A-Za-z0-9]+$ && "$workspace" == *::* ]] || continue
  path=$(local_path "${workspace#*::}") || continue
  normalized_workers+="$dispatch|$terminal|$terminal_state|$state|$liveness|$path|$host"$'\n'
  recorded_worker "$dispatch" "$terminal" || continue
  case "$state" in succeeded|failed|stopped|abandoned) ;; *) continue ;; esac
  case "$terminal_state" in
    reclaimable)
      safe+=("settled worker terminal $terminal (release $dispatch)")
      releases+=("$dispatch")
      ;;
    released)
      if [ "$liveness" = exited ]; then
        owned_paths+="$path"$'\n'
        for handle in "$dispatch" "$terminal"; do
          [ -n "$handle" ] && [ -n "$(session_row "$handle")" ] || continue
          safe+=("finished session row $handle")
          sessions+=("$handle")
        done
      fi
      ;;
  esac
done <<< "$workers"
workers=$normalized_workers

while IFS= read -r repo; do
  repo=$(local_path "$repo") || die "unsupported project path"
  review_project "$repo"
done < <(printf '%s\n' "$config" | awk -F '\t' '$1 ~ /^\/projects\/[0-9]+\/path$/ && $2 == "string" { print $3 }')

# A terminal task status in the open list is legacy state. The closing event
# must already be in the history before cleanup can remove the row.
if [ -f "$folder/state/tasks.md" ] && [ -f "$folder/reports/index.md" ]; then
  closed=$(awk -F ' · ' '$1 ~ /^- / && NF == 3 { last[$2] = $3 }
    END { for (id in last) if (last[id] ~ /^(closed|cancelled)([^[:alnum:]]|$)/) print id }' "$folder/reports/index.md")
  while IFS='|' read -r _ id _ _ status _; do
    read -r id <<< "$id"
    read -r status <<< "$status"
    [[ "$id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$status" =~ ^(closed|cancelled)([^[:alnum:]]|$) ]] || continue
    printf '%s\n' "$closed" | grep -Fxq -- "$id" || continue
    safe+=("closed task item $id")
    tasks+=("$id" "$status")
  done < "$folder/state/tasks.md"
fi

printf 'Would remove\n'
for item in "${safe[@]}"; do printf -- '- %s\n' "$item"; done
printf '\nNeeds the user’s OK\n'
for item in "${approval[@]}"; do printf -- '- %s\n' "$item"; done
printf 'List any separately requested project files or data for the user before deleting them.\n'
[ "$apply" = --apply ] || exit 0

if [ "${#worktrees[@]}" -gt 0 ]; then
  current_workers=$(worker_inventory)
  [ "$current_workers" = "$(printf '%s\n' "$original_workers")" ] || die "worker inventory changed; preview again"
fi
for ((index=0; index<${#worktrees[@]}; index+=6)); do
  path=${worktrees[index]}; repo=${worktrees[index+1]}; ref=${worktrees[index+2]}
  commit=${worktrees[index+3]}; base=${worktrees[index+4]}; branch=${worktrees[index+5]}
  [ "$(git -C "$path" symbolic-ref HEAD)" = "$ref" ] &&
    [ "$(git -C "$path" rev-parse HEAD)" = "$commit" ] &&
    [ -z "$(git -C "$path" status --porcelain=v1 --untracked-files=all --ignored --ignore-submodules=none)" ] &&
    git -C "$repo" merge-base --is-ancestor "$commit" "$base" &&
    no_live_sessions "$path" || die "worktree changed; preview again: $path"
  change_orca worktree rm --worktree "path:$path"
  if [ -n "$branch" ] && [ "$(git -C "$repo" rev-parse --verify --quiet "$ref")" = "$commit" ]; then
    git -C "$repo" branch -d -- "$branch"
  fi
done
for dispatch in "${releases[@]}"; do
  change_orca orchestration worker-release --dispatch "$dispatch"
done
for handle in "${sessions[@]}"; do
  [ -n "$(session_row "$handle")" ] || continue
  bash "$here/record.sh" session close "$folder" "$handle" "cleanup: Orca worker released and exited"
done
for ((index=0; index<${#tasks[@]}; index+=2)); do
  bash "$here/record.sh" task "$folder" "${tasks[index]}" "${tasks[index+1]}"
done
