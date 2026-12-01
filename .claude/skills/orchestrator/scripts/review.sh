#!/usr/bin/env bash
# review.sh: whether a phase gets an external review (references/review-switch.md).
#
#   review.sh <sub folder> <phase>      prints "on" or "off: <why>"; exit 0 on, 1 off
#   review.sh short-path <sub folder> [<base>]
#     prints "short path: ok" or "short path: no (<reason>)" and exits 0. Errors exit 1.
#   review.sh done-claim <worktree> <base> <sha>...
#     checks commits in <base>..HEAD and prints the count of uncommitted files.
#     Exit 0 for a clean, verified claim, 1 for missing commits or uncommitted files,
#     and 2 for bad usage or if Git could not check the claim.
#
# The sub runs it before each phase, so a change takes effect without a restart.
# The top-level "review" block: { "enabled": true|false, "phases": [...] }. It is read
# with json-fields.awk by complete path (/review/enabled, /review/phases/<n>), so a
# nested "agents.review" is never taken for it.
#   enabled  the sub's own .orchestrator.json wins if it sets it; otherwise the super's
#            (the nearest "level": "super" above the sub); otherwise on.
#   phases   the sub's own list, otherwise the super's, otherwise spec and code.
#            An explicit empty list is off too.
# Short path checks the linked project's HEAD against its active prime in
# state/branches.md or main. A caller in a linked worktree checks that worktree.
# Contract paths are repo-relative paths or globs in the local contracts map's
# Paths column, or bullets under "Contract paths" in the sub's memory.md.

die() { printf 'review.sh: %s\n' "$*" >&2; exit 1; }
done_claim_usage() { echo 'usage: review.sh done-claim <worktree> <base> <sha>...' >&2; return 2; }

done_claim() {
  [ "$#" -ge 3 ] || { done_claim_usage; return 2; }
  local worktree=${1%$'\r'} base=${2%$'\r'} sha log status oid commit uncommitted result=0
  worktree=${worktree//\\//}
  shift 2
  [ -n "$worktree" ] && [ -n "$base" ] || { done_claim_usage; return 2; }
  log=$(git -C "$worktree" log --no-color --no-notes --no-show-signature --format='%H%x09%h %s' --end-of-options "$base..HEAD" --) || return 2
  status=$(git -C "$worktree" status --porcelain --untracked-files=all --ignore-submodules=none) || return 2

  for sha in "$@"; do
    sha=${sha%$'\r'}
    commit=
    case "$sha" in
      ''|*[!0-9a-fA-F]*) ;;
      *)
        oid=$(git -C "$worktree" rev-parse --disambiguate="$sha") || return 2
        commit=$(awk -F '\t' -v oid="$oid" '$1 == oid { sub(/^[^\t]*\t/, ""); print; exit }' <<< "$log")
        ;;
    esac
    if [ -n "$commit" ]; then
      printf 'ok %s\n' "$commit"
    else
      printf 'missing %s\n' "$sha"
      result=1
    fi
  done

  uncommitted=$(awk 'NF { n++ } END { print n+0 }' <<< "$status")
  printf 'uncommitted: %s files\n' "$uncommitted"
  [ "$uncommitted" -eq 0 ] || result=1
  return "$result"
}

if [ "${1:-}" = done-claim ]; then shift; done_claim "$@"; exit $?; fi

mode=phase
if [ "${1:-}" = short-path ]; then
  mode=short-path; shift
  [ "$#" -ge 1 ] && [ "$#" -le 2 ] || die "usage: review.sh short-path <sub folder> [<base>]"
else
  [ "$#" -eq 2 ] || { echo "usage: review.sh <sub folder> <phase>" >&2; exit 2; }
fi
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
folder=${1//\\//}; folder=${folder%$'\r'}; phase=${2:-}
[ -n "$folder" ] && dir=$(CDPATH= cd -- "$folder" 2>/dev/null && pwd) || die "folder not found: $folder"
tab=$(printf '\t')

# fields <file>: the tab-separated path/type/value rows.
fields() { [ -f "$1" ] && awk -f "$here/json-fields.awk" "$1" 2>/dev/null; }
enabled() { printf '%s\n' "$1" | sed -n "s|^/review/enabled${tab}literal${tab}||p" | head -1; }
has_phases() { printf '%s\n' "$1" | grep -q "^/review/phases${tab}\[${tab}"; }
phases() { printf '%s\n' "$1" | sed -n "s|^/review/phases/[0-9]*${tab}string${tab}||p" | tr '\n' ',' | sed 's/,$//'; }

active_primes() {
  [ -e "$1" ] || return 0
  awk -F '|' '$6 ~ /^[[:space:]]*`?active`?[[:space:]]*$/ {
    gsub(/^[[:space:]`]+|[[:space:]`]+$/, "", $3)
    if ($3 != "") print $3
  }' "$1"
}

contract_paths() {
  awk -F '|' '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    function paths(cell) {
      if (cell !~ /`/) {
        cell = trim(cell)
        if (cell != "" && cell !~ /^[-:]+$/) print cell
      } else {
        while (match(cell, /`[^`]+`/)) {
          print substr(cell, RSTART + 1, RLENGTH - 2)
          cell = substr(cell, RSTART + RLENGTH)
        }
      }
    }
    FNR == 1 { standalone = map = FILENAME ~ /\/contracts\.md$/; bullets = col = 0 }
    /^[[:space:]]*#+[[:space:]]/ {
      heading = tolower($0)
      bullets = heading ~ /#+[[:space:]]+contract paths([[:space:]]|$)/
      map = standalone || bullets || heading ~ /#+[[:space:]]+contracts([[:space:]]|$)/
      col = 0
      next
    }
    map && /^[[:space:]]*\|/ {
      if (col) paths($col)
      else for (i = 2; i <= NF; i++)
        if (tolower(trim($i)) ~ /^(contract )?paths?$/) { col = i; break }
      next
    }
    { col = 0 }
    bullets && /^[[:space:]]*[-*][[:space:]]/ {
      sub(/^[[:space:]]*[-*][[:space:]]+/, "")
      paths($0)
    }
  ' "$@"
}

code_path() {
  case "/$1" in */test/*|*/tests/*|*/__tests__/*) return 1 ;; esac
  case "${1##*/}" in *.test.*|*_test.*|*.spec.*) return 1 ;; esac
}

short_path() (
  local base=$1 config= setting repo project_git cwd_git stats row path old candidate pattern paths count=0
  local maps=() patterns=()
  if [ -e "$dir/.orchestrator.json" ]; then
    config=$(fields "$dir/.orchestrator.json") || die "cannot read $dir/.orchestrator.json"
  fi
  setting=$(printf '%s\n' "$config" | awk -F '\t' '$1 == "/short_path" {print $2 "\t" $3; exit}')
  case "$setting" in
    ''|"literal${tab}true") ;;
    "literal${tab}false") echo 'short path: no (disabled)'; return 0 ;;
    *) die "short_path must be true or false" ;;
  esac

  if [ -z "$base" ]; then
    base=$(active_primes "$dir/state/branches.md") || die "cannot read $dir/state/branches.md"
    case "$base" in *$'\n'*) die "multiple active prime branches, specify a base" ;; esac
    base=${base:-main}
  fi
  base=${base%$'\r'}
  case "$base" in -*|'') die "invalid base: $base" ;; esac

  repo=$(printf '%s\n' "$config" | awk -F '\t' '$1 == "/projects/0/path" && $2 == "string" {print $3; exit}')
  if [ -n "$repo" ]; then
    repo=${repo//\\//}
    case "$repo" in /*|[A-Za-z]:/*) ;; *) repo="$dir/$repo" ;; esac
    # If the check is run from a worker checkout, use its HEAD for this project.
    if project_git=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) &&
       cwd_git=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) &&
       [ "$cwd_git" = "$project_git" ]; then
      repo=$PWD
    fi
  else
    repo=$dir
  fi

  for path in "$dir/memory.md" "$dir/memory/contracts.md"; do
    [ ! -e "$path" ] || maps+=("$path")
  done
  if [ "${#maps[@]}" -gt 0 ]; then
    paths=$(contract_paths "${maps[@]}") || die "cannot read contract paths in $dir"
    while IFS= read -r pattern; do
      pattern=${pattern#./}; pattern=${pattern%/}
      [ -z "$pattern" ] || patterns+=("$pattern")
    done < <(printf '%s\n' "$paths")
  fi

  # --numstat -z is the machine-readable stat format. A rename has two paths.
  stats=$(mktemp) || die "cannot prepare diff"
  trap 'rm -f -- "$stats"' EXIT
  git -C "$repo" diff --numstat -z --find-renames --no-ext-diff --no-relative "$base...HEAD" -- > "$stats" ||
    die "cannot compare $base...HEAD in $repo"
  while IFS= read -r -d '' row; do
    path=${row#*"$tab"}; path=${path#*"$tab"}
    old=
    if [ -z "$path" ]; then
      IFS= read -r -d '' old && IFS= read -r -d '' path || die "incomplete rename in diff"
    fi
    for candidate in "$old" "$path"; do
      [ -n "$candidate" ] || continue
      for pattern in "${patterns[@]}"; do
        if [[ $candidate == $pattern || $candidate == $pattern/* ]]; then
          printf 'short path: no (contract path %s)\n' "$candidate"
          return 0
        fi
      done
    done
    if code_path "$path" || { [ -n "$old" ] && code_path "$old"; }; then count=$((count + 1)); fi
  done < "$stats"

  if [ "$count" -le 5 ]; then echo 'short path: ok'
  else printf 'short path: no (%s code files)\n' "$count"; fi
)

if [ "$mode" = short-path ]; then short_path "$phase"; exit $?; fi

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
