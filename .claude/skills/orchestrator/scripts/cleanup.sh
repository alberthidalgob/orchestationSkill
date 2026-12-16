#!/usr/bin/env bash
# cleanup.sh: review a sub's finished work at a task boundary (roles/sub.md).
#
#   cleanup.sh <folder> [--apply]
#   cleanup.sh <folder> [--apply] --retain <worktree-path> [--delete-branch] -- <candidate-path>...
#
# Dry run by default. Applying releases settled workers, clears a verified dead
# lock and removes eligible checkouts. Branch deletion requires --retain and --delete-branch.

set -euo pipefail
die() { printf 'cleanup.sh: %s\n' "$*" >&2; exit 1; }
usage() { die "usage: cleanup.sh <folder> [--apply] [--retain <path> [--delete-branch] -- <candidate-path>...]"; }
[ "$#" -ge 1 ] || usage
folder=$(cd "$1" && pwd)
shift
apply=''; retained=''; delete_branch=''
if [ "${1:-}" = --apply ]; then apply=$1; shift; fi
if [ "$#" -gt 0 ]; then
  [[ "$#" -ge 4 && "$1" == --retain && -n "$2" ]] || usage
  retained=$2
  shift 2
  if [ "$1" = --delete-branch ]; then delete_branch=$1; shift; fi
  [[ "$#" -ge 2 && "$1" == -- ]] || usage
  shift
fi
here=$(cd "$(dirname "$0")" && pwd)
safe=(); approval=(); releases=(); worktrees=(); prunes=(); sessions=(); tasks=()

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
  if [[ "$1" != *\\* && "$1" != *\"* ]]; then printf '%s\n' "$1"; return; fi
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
  # A done agent in Orca is open and idle: any listed agent row keeps the checkout.
  printf '%s\n' "$agents" | awk -F '\t' '
    $1 == "/result/agents" && $2 == "[" { array = 1 }
    $1 ~ /^\/result\/agents\// { busy = 1 }
    END { exit !(array && !busy) }'
}

report_independent_session() {
  local lock="$folder/state/lock.md" id worktree
  [ -r "$lock" ] || return 0
  id=$(awk '
    { sub(/\r$/, ""); sub(/^- /, "") }
    /^Identity: / {
      identity = $2
      gsub(/^\140|\140$/, "", identity)
    }
    /^Kind: \140?agent session([[:space:]\140]|$)/ { independent = 1 }
    END { if (independent && identity ~ /^orca_session_id:[A-Za-z0-9_.-]+$/) print identity }
  ' "$lock")
  [ -n "$id" ] || return 0
  worktree=$(cd "$folder" && (pwd -W 2>/dev/null || pwd)) || return 1
  if bash "$here/session.sh" alive "$id" "path:$worktree"; then
    printf 'independent session %s: open\n' "$id"
  elif [ "$?" = 2 ]; then
    printf 'independent session %s: unverified\n' "$id"
  fi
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

# Both modes rely on the local host's advertised keep-branch policy,
# not on the CLI version or its help output (the CLI can talk to older hosts).
branch_policy_host() {
  local status
  status=$(read_orca status) || return
  [ "$(field "$status" /result/target/kind)" = local ] &&
    [ "$(field "$status" /result/runtime/reachable)" = true ] &&
    printf '%s\n' "$status" | awk -F '\t' '
      $1 ~ /^\/result\/runtime\/capabilities\/[0-9]+$/ &&
      $3 == "worktree.remove-branch-policy.v1" { found = 1 }
      END { exit !found }' || return 1
  field "$status" /result/runtime/runtimeId
}

remove_worktree() {
  local runtime=$1 selector=$2 path=$3 repo=$4 ref=$5 head=$6 receipt tip
  shift 6
  [ "$(branch_policy_host)" = "$runtime" ] || die "Orca host changed; preview again: $path"
  receipt=$(change_orca --whole worktree rm --worktree "$selector" "$@" | json_fields) ||
    die "Orca removal failed for $path"
  [ "$(field "$receipt" /ok)" = true ] && [ ! -e "$path" ] ||
    die "could not confirm removal of $path"
  tip=$(git -C "$repo" rev-parse --verify --quiet "$ref") || tip=''
  if [ "$#" -gt 0 ] && [ -z "$tip" ]; then
    printf 'Removed %s and branch %s\n' "$path" "${ref#refs/heads/}"
  else
    [ "$tip" = "$head" ] || die "could not verify retained branch $ref after removing $path"
    printf 'Removed %s; retained branch %s at %s\n' "$path" "${ref#refs/heads/}" "$head"
  fi
}

worktree_changes() {
  git -c core.fsmonitor=false -C "$1" status --porcelain=v1 --untracked-files=all --ignore-submodules=none
}

index_visible() {
  # Git status can omit tracked files marked assume-unchanged or skip-worktree.
  git -C "$1" ls-files -v | awk '/^[a-zS] / { hidden=1 } END { exit hidden }'
}

workspace_fields() {
  read_orca worktree show --worktree "$1" | awk -F '\t' '
    $1 ~ /^\/result\/worktree\// { sub(/^\/result\/worktree/, "", $1); OFS = "\t"; $2 = $2; print }'
}

git_path() {
  local top
  top=$(git -C "$1" rev-parse --show-toplevel) || return
  [ "$(cd "$1" && pwd -P)" = "$(cd "$top" && pwd -P)" ] || return 1
  printf '%s\n' "$top"
}

settled_task() {
  local run=$1 task=$2 listing status
  [[ "$run" =~ ^run_[a-zA-Z0-9]+$ && "$task" =~ ^task_[a-zA-Z0-9]+$ ]] || return 1
  listing=$(read_orca orchestration task-list --run "$run") || return
  [ "$(field "$listing" /result/runId)" = "$run" ] || return 1
  status=$(printf '%s\n' "$listing" | awk -F '\t' -v task="$task" '
    $1 ~ /^\/result\/tasks\/[0-9]+\/(id|status)$/ {
      split($1, p, "/"); rows[p[4],p[5]] = $3; seen[p[4]] = 1
    }
    END { for (i in seen) if (rows[i,"id"] == task) print rows[i,"status"] }')
  case "$status" in completed|cancelled|canceled) return 0 ;; *) return 1 ;; esac
}

no_pending_work() {
  local id=$1 path=$2 cursor='' page rows run task terminal liveness workspace more worker_path
  local args
  while :; do
    args=()
    [ -z "$cursor" ] || args+=(--cursor "$cursor")
    # A bound caller only sees its own Run. Ask for the host-wide inventory.
    page=$(unset ORCA_TERMINAL_HANDLE ORCA_AGENT_SESSION_ID ORCA_STRUCTURED_SESSION
      read_orca orchestration worker-list --full --limit 100 "${args[@]}") || return
    [ "$(field "$page" /result/scope/source)" = all ] &&
      printf '%s\n' "$page" | grep -q $'^/result/workers\t\\[\t$' || return 1
    rows=$(printf '%s\n' "$page" | awk -F '\t' '
      $1 ~ /^\/result\/workers\/[0-9]+\// {
        split($1, p, "/"); seen[p[4]] = 1; sub(/^\/result\/workers\/[0-9]+\//, "", $1)
        rows[p[4],$1] = $3
      }
      END { for (i in seen) printf "%s|%s|%s|%s|%s\n", rows[i,"runId"], rows[i,"taskId"],
        rows[i,"terminalState"], rows[i,"projection/liveness/verdict"],
        rows[i,"projection/workspace/id"] }')
    while IFS='|' read -r run task terminal liveness workspace; do
      [ -n "$rows" ] || break
      [[ -n "$workspace" && "$workspace" != null ]] || return 1
      if [ "$workspace" != "$id" ]; then
        [[ "$workspace" == *::* ]] || continue
        worker_path=${workspace#*::}
        if [[ "$worker_path" == *\\* || "$worker_path" == *\"* ]]; then
          worker_path=$(local_path "$worker_path") || return 1
        fi
        [[ "$worker_path" -ef "$path" ]] || continue
      fi
      [ "$terminal" = released ] && [ "$liveness" = exited ] &&
        settled_task "$run" "$task" || return 1
    done <<< "$rows"
    more=$(field "$page" /result/page/hasMore)
    [ "$more" != false ] || return 0
    page=$(field "$page" /result/page/nextCursor)
    [[ "$more" == true && "$page" =~ ^[a-zA-Z0-9_=/+-]+$ && "$page" != "$cursor" ]] || return 1
    cursor=$page
  done
}

registered_checkout() {
  local path=$1 ref=$2 head=$3
  local entry count=0 found=0 matching=0 saw_ref=0 saw_head=0 blocked=0
  git -C "$path" worktree list --porcelain -z | {
    while IFS= read -r -d '' entry; do
      case "$entry" in
        'worktree '*) count=$((count + 1)); [ "$entry" != "worktree $path" ] || matching=1 ;;
        "HEAD $head") saw_head=1 ;;
        "branch $ref") saw_ref=1 ;;
        locked|locked\ *|prunable|prunable\ *) blocked=1 ;;
        '')
          if (( count > 1 && matching && saw_head && saw_ref && !blocked )); then
            found=$((found + 1))
          fi
          matching=0; saw_ref=0; saw_head=0; blocked=0
          ;;
      esac
    done
    [ "$found" -eq 1 ]
  }
}

redundant_candidate() {
  local path=$1 candidate id selector role protected run task terminals agents head ref changes retained git_dir marker
  candidate=$(workspace_fields "path:$path") || return
  id=$(field "$candidate" /id)
  selector=$(field "$candidate" /address/worktree)
  [[ "$id" == "$keeper_repo::$path" && "$selector" =~ ^identity:wt2:local:[a-zA-Z0-9-]+$ ]] &&
    [ "$(field "$candidate" /path)" = "$path" ] &&
    [ "$(field "$candidate" /hostId)" = local ] &&
    [ "$(field "$candidate" /isMainWorktree)" = false ] || return 1
  for role in current active; do
    protected=$(workspace_fields "$role") || return
    [ -n "$(field "$protected" /id)" ] && [ "$(field "$protected" /id)" != "$id" ] || return 1
    protected=$(local_path "$(field "$protected" /path)") || return
    [[ -n "$protected" && ! "$protected" -ef "$path" ]] || return 1
  done
  run=$(field "$candidate" /workspaceLineage/orchestrationRunId)
  task=$(field "$candidate" /workspaceLineage/taskId)
  if [[ -n "${run#null}${task#null}" ]]; then settled_task "$run" "$task" || return 1; fi
  no_pending_work "$id" "$path" || return 1
  terminals=$(read_orca terminal list --worktree "$selector") || return
  agents=$(read_orca agent list --worktree "$selector") || return
  [ "$(field "$terminals" /result/truncated)" = false ] &&
    [ "$(field "$terminals" /result/totalCount)" = 0 ] &&
    [ "$(field "$agents" /result/truncated)" = false ] &&
    [ "$(field "$agents" /result/hostScope/hostIds/0)" = local ] &&
    [ "$(field "$terminals" /result/hostScope/hostIds/0)" = local ] || return 1
  # Even a done chat can still be open, so keep any workspace with an agent row.
  printf '%s\n' "$agents" | awk -F '\t' '
    $1 == "/result/agents" && $2 == "[" { array = 1 }
    $1 ~ /^\/result\/agents\// { busy = 1 }
    END { exit !(array && !busy) }' || return 1
  [ "$(git -C "$path" rev-parse --path-format=absolute --git-common-dir)" = "$common_dir" ] || return 1
  ref=$(git -C "$path" symbolic-ref -q HEAD) || return
  head=$(git -C "$path" rev-parse --verify HEAD) || return
  [[ "$ref" == refs/heads/* ]] &&
    [ "$head" = "$(field "$candidate" /head)" ] &&
    [ "$ref" = "$(field "$candidate" /branch)" ] &&
    registered_checkout "$path" "$ref" "$head" || return 1
  retained=$(workspace_fields "path:$keeper") || return
  git_dir=$(git -C "$path" rev-parse --absolute-git-dir) || return
  for marker in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD REBASE_HEAD rebase-apply rebase-merge sequencer BISECT_START; do
    [ ! -e "$git_dir/$marker" ] || return 1
  done
  index_visible "$path" || return 1
  changes=$(worktree_changes "$path") || return
  [ -z "$changes" ] &&
    [ "$(field "$retained" /id)" = "$keeper_repo::$keeper" ] &&
    [ "$(field "$retained" /address/worktree)" = "$keeper_selector" ] &&
    [ "$(field "$retained" /head)" = "$keeper_head" ] &&
    [ "$(git -C "$keeper" rev-parse --verify HEAD)" = "$keeper_head" ] &&
    GIT_NO_REPLACE_OBJECTS=1 GIT_GRAFT_FILE=/dev/null git -c advice.graftFileDeprecated=false -C "$path" merge-base --is-ancestor "$head" "$keeper_head" || return 1
  printf '%s\n' "$selector" "$ref" "$head"
}

redundant_cleanup() {
  local keeper keeper_fields keeper_head keeper_repo keeper_selector common_dir runtime caller path candidate proof ref head i
  local paths=() proofs=() branch_option=()
  caller=$(git rev-parse --show-toplevel 2>/dev/null || :)
  keeper=$(git_path "$1") || die "retained path must be a Git worktree root"
  shift
  keeper_fields=$(workspace_fields "path:$keeper") || die "Orca could not verify $keeper"
  keeper_repo=$(field "$keeper_fields" /repoId)
  keeper_selector=$(field "$keeper_fields" /address/worktree)
  keeper_head=$(git -C "$keeper" rev-parse --verify HEAD)
  common_dir=$(git -C "$keeper" rev-parse --path-format=absolute --git-common-dir)
  [[ -n "$keeper_repo" && "$keeper_selector" =~ ^identity:wt2:local:[a-zA-Z0-9-]+$ ]] &&
    [ "$(field "$keeper_fields" /hostId)" = local ] &&
    [ "$(field "$keeper_fields" /id)" = "$keeper_repo::$keeper" ] &&
    [ "$(field "$keeper_fields" /head)" = "$keeper_head" ] || die "Orca could not verify $keeper"
  runtime=$(branch_policy_host) && [ -n "$runtime" ] || die "local Orca host has no verified keep-branch policy"
  [ -z "$delete_branch" ] || branch_option+=("$delete_branch")
  no_open_records
  for candidate in "$@"; do
    if path=$(git_path "$candidate") &&
      [[ ! "$path" -ef "$keeper" && ! "$path" -ef "$caller" ]] &&
      proof=$(redundant_candidate "$path"); then
      if printf '%s\n' "${paths[@]}" | grep -Fxq -- "$path"; then continue; fi
      ref=$(printf '%s\n' "$proof" | sed -n '2p')
      if [ -n "$delete_branch" ]; then
        printf 'Would remove %s and ask Orca to delete branch %s if safe\n' "$path" "${ref#refs/heads/}"
      else
        printf 'Would remove %s (keep branch %s)\n' "$path" "${ref#refs/heads/}"
      fi
      paths+=("$path"); proofs+=("$proof")
    else
      printf 'Keeping %s (not verified as idle, clean and redundant)\n' "$candidate"
    fi
  done
  [ "$apply" = --apply ] || return 0
  for i in "${!paths[@]}"; do
    path=${paths[i]}
    no_open_records
    proof=$(redundant_candidate "$path") &&
      [ "$proof" = "${proofs[i]}" ] || die "worktree or host changed; preview again: $path"
    ref=$(printf '%s\n' "$proof" | sed -n '2p')
    head=$(printf '%s\n' "$proof" | sed -n '3p')
    remove_worktree "$runtime" "${proof%%$'\n'*}" "$path" "$keeper" "$ref" "$head" "${branch_option[@]}"
  done
}

no_open_records() {
  [ ! -s "$folder/state/pending-records" ] || die "flush records before cleanup"
  [ ! -f "$folder/state/tasks.md" ] || awk -F '|' '
    /^\|/ && $2 !~ /^[[:space:]]*(ID|-+)[[:space:]]*$/ &&
      $5 !~ /^[[:space:]]*(closed|cancelled)([^[:alnum:]]|$)/ { pending = 1 }
    END { exit pending }' "$folder/state/tasks.md" ||
    die "open task records prevent redundant worktree cleanup"
}

review_worktree() {
  local path=$1 ref=$2 repo=$3
  local changes commit base branch
  [[ "$ref" == refs/heads/* ]] || return 0
  branch=${ref#refs/heads/}
  if ! changes=$(worktree_changes "$path") || ! index_visible "$path"; then
    approval+=("worktree $path (could not verify a clean checkout)")
    return 0
  fi
  if [ -n "$changes" ]; then
    approval+=("worktree $path and its changed or extra files"$'\n'"$changes")
  fi
  if ! commit=$(git -C "$repo" rev-parse --verify "$ref") ||
    ! base=$(integration_ref "$repo") || ! git -C "$repo" merge-base --is-ancestor "$commit" "$base"; then
    approval+=("unmerged branch $branch in $repo (worktree $path)")
    return 0
  fi
  [ -z "$changes" ] && registered_checkout "$path" "$ref" "$commit" || return 0
  if ! no_live_sessions "$path"; then
    approval+=("kept worktree $path (a terminal or agent session is still listed there, even if done)")
    return 0
  fi
  if [ -z "$runtime" ]; then
    approval+=("finished worktree $path (local Orca host has no verified keep-branch policy)")
    return 0
  fi
  safe+=("finished worktree $path (keep branch $branch)")
  worktrees+=("$path" "$repo" "$ref" "$commit" "$base")
}

idle_worker_path() {
  printf '%s\n' "$workers" | awk -F '|' -v path="$1" '
    $6 == path { seen = 1; if ($3 != "released" || $5 != "exited") busy = 1 }
    END { exit !(seen && !busy) }' &&
    printf '%s\n' "$owned_paths" | grep -Fxq -- "$1"
}

worktree_listing() { git -C "$1" worktree list --porcelain -z | tr '\0' '\n'; }

review_project() {
  local repo=$1 paths entry path='' ref='' main=1 prunable=0 prune_blocked=0
  local stale=()
  paths=$(worktree_listing "$repo")
  while IFS= read -r entry; do
    case "$entry" in
      'worktree '*) path=${entry#worktree } ;;
      'branch '*) ref=${entry#branch } ;;
      prunable|prunable\ *) prunable=1 ;;
      '')
        if [ "$prunable" -eq 1 ]; then
          if [ ! -e "$path" ] && [ ! -L "$path" ] && idle_worker_path "$path"; then
            stale+=("$path")
          else
            prune_blocked=1
          fi
        elif [ "$main" -eq 0 ] && [ -n "$path" ] && idle_worker_path "$path"; then
          review_worktree "$path" "$ref" "$repo"
        fi
        main=0; path=''; ref=''; prunable=0
        ;;
    esac
  done <<< "$paths"$'\n'
  [ "${#stale[@]}" -gt 0 ] || return 0
  # Git prunes a whole repository at once, so do not prune another worker's record.
  if [ "$prune_blocked" -eq 0 ]; then
    for path in "${stale[@]}"; do safe+=("prunable worktree $path (keep branch)"); done
    prunes+=("$repo" "$paths")
  else
    for path in "${stale[@]}"; do
      approval+=("prunable worktree $path (repository also has out-of-scope prunable worktrees)")
    done
  fi
}

config=$(json_fields < "$folder/.orchestrator.json")
[ "$(field "$config" /level)" = sub ] || die "expected a sub's .orchestrator.json"
report_independent_session
if [ -n "$retained" ]; then
  redundant_cleanup "$retained" "$@"
  exit 0
fi
if [ -s "$folder/state/pending-records" ]; then die "flush records before cleanup"; fi
collect_workers() {
  local dispatch terminal terminal_state state liveness workspace host path handle
  original_workers=$(worker_inventory)
  owned_paths=''
  workers=''
  releases=(); sessions=()
  while IFS='|' read -r dispatch terminal terminal_state state liveness workspace host; do
    [[ "$host" == local && "$dispatch" =~ ^ctx_[A-Za-z0-9]+$ && "$workspace" == *::* ]] || continue
    path=$(local_path "${workspace#*::}") || continue
    workers+="$dispatch|$terminal|$terminal_state|$state|$liveness|$path|$host"$'\n'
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
  done <<< "$original_workers"
}

stale_lock() {
  local id
  id=$(bash "$here/lock.sh" session-owner "$folder/state/lock.md") || return 1
  bash "$here/session.sh" absent "$native_folder" "$id" || return 1
  # A resumed terminal agent may not be back in the agent inventory until its next turn.
  if [[ "$id" == orca_session_id:* ]]; then
    bash "$here/session.sh" no-terminal "$native_folder" || return 1
  fi
  printf '%s\n' "$id"
}

review_projects() {
  local repo
  while IFS= read -r repo; do
    repo=$(local_path "$repo") || die "unsupported project path"
    review_project "$repo"
  done < <(printf '%s\n' "$config" | awk -F '\t' '$1 ~ /^\/projects\/[0-9]+\/path$/ && $2 == "string" { print $3 }')
}

collect_workers
runtime=$(branch_policy_host) || runtime=''
review_projects
native_folder=$(cd "$folder" && (pwd -W 2>/dev/null || pwd))
lock="$folder/state/lock.md"
snapshot=$(cat -- "$lock" 2>/dev/null) || snapshot=''
lock_id=$(stale_lock) || lock_id=''
[ -z "$lock_id" ] || safe+=("dead session lock $lock_id")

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

if [ "${#releases[@]}" -gt 0 ]; then
  current_workers=$(worker_inventory)
  [ "$current_workers" = "$original_workers" ] || die "worker inventory changed; preview again"
  for dispatch in "${releases[@]}"; do
    change_orca orchestration worker-release --dispatch "$dispatch"
  done
  # A release can make a checkout eligible in this cleanup call.
  safe=(); approval=(); worktrees=(); prunes=()
  collect_workers
  review_projects
  for item in "${approval[@]}"; do printf 'Still needs the user’s OK: %s\n' "$item"; done
fi

if [ "${#worktrees[@]}" -gt 0 ] || [ "${#prunes[@]}" -gt 0 ]; then
  current_workers=$(worker_inventory)
  [ "$current_workers" = "$(printf '%s\n' "$original_workers")" ] || die "worker inventory changed; preview again"
fi
for ((index=0; index<${#prunes[@]}; index+=2)); do
  repo=${prunes[index]}
  [ "$(worktree_listing "$repo")" = "${prunes[index+1]}" ] || die "worktree inventory changed; preview again: $repo"
  git -C "$repo" worktree prune --expire now
done
for ((index=0; index<${#worktrees[@]}; index+=5)); do
  path=${worktrees[index]}; repo=${worktrees[index+1]}; ref=${worktrees[index+2]}
  commit=${worktrees[index+3]}; base=${worktrees[index+4]}
  [ "$(git -C "$path" symbolic-ref HEAD)" = "$ref" ] &&
    [ "$(git -C "$path" rev-parse HEAD)" = "$commit" ] &&
    registered_checkout "$path" "$ref" "$commit" &&
    index_visible "$path" &&
    changes=$(worktree_changes "$path") && [ -z "$changes" ] &&
    git -C "$repo" merge-base --is-ancestor "$commit" "$base" &&
    no_live_sessions "$path" || die "worktree changed; preview again: $path"
  remove_worktree "$runtime" "path:$path" "$path" "$repo" "$ref" "$commit"
done
for handle in "${sessions[@]}"; do
  [ -n "$(session_row "$handle")" ] || continue
  bash "$here/record.sh" session close "$folder" "$handle" "cleanup: Orca worker released and exited"
done
for ((index=0; index<${#tasks[@]}; index+=2)); do
  bash "$here/record.sh" task "$folder" "${tasks[index]}" "${tasks[index+1]}"
done
if [ -n "$lock_id" ] && [ "$(stale_lock)" = "$lock_id" ]; then
  bash "$here/lock.sh" session-drop "$lock" "$lock_id" "$snapshot" || die "session lock changed; preview again"
  printf 'Released the dead session lock for %s.\n' "$lock_id"
fi
