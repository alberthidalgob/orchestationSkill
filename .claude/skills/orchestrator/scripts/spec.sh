#!/usr/bin/env bash
# spec.sh: fill the fixed parts of a worker specification (references/task-spec.md).
#
#   spec.sh <spec|tests|code|verify|review-tests|review-code|review|generic> <folder> <task ID> [--out <file>] [--to <receiver>]
#
# Prints the specification unless --out is given. Edit only the marked task section.

set -eu
die() { printf 'spec.sh: %s\n' "$*" >&2; exit 1; }
usage() { die "usage: spec.sh <kind> <folder> <task ID> [--out <file>] [--to <receiver>]"; }
[ "$#" -ge 3 ] || usage
kind=$1; folder=$2; task=$3
shift 3
out=; receiver=
while [ "$#" -gt 0 ]; do
  [ "$#" -ge 2 ] && [ -n "$2" ] || usage
  case "$1" in
    --out) [ -z "$out" ] || usage; out=$2 ;;
    --to) [ -z "$receiver" ] || usage; receiver=$2 ;;
    *) usage ;;
  esac
  shift 2
done
review_phase=
case "$kind" in
  review-tests|review-code) review_phase=${kind#review-}; kind=review ;;
  spec|tests|code|verify|review|generic) ;;
  *) die "unknown kind: $kind" ;;
esac
[[ "$task" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "invalid task ID: $task"
skill=$(cd "$(dirname "$0")/.." && { pwd -W 2>/dev/null || pwd; })
fields=$(awk -f "$skill/scripts/json-fields.awk" "$folder/.orchestrator.json")

field() { printf '%s\n' "$fields" | awk -F '\t' -v path="$1" '$1 == path && $2 == "string" { print $3 }'; }
sender=$(field /name)
blind=$(field /blind)
case "${blind:-instructed}" in instructed|enforced|off) ;; *) die "invalid blind mode: $blind" ;; esac

print_scope() {
  printf '\n### Rules and branch\n'
  printf 'Follow the constraints and ownership in the task section. Ask the sender about ambiguity or conflicts. Read only the receiver project rules supplied for this assignment.\n'
  printf 'Write only inside your own worktree or folder, including through links and junctions. Keep writes out of other repositories and the skill. An outside default target needs the owner’s OK before use.\n'
  if [ "$kind" != verify ] && [ "$kind" != review ]; then
    printf 'If the task calls for commits, follow its Contributing instructions for commit format, scope, checks, prohibited files and the PR destination or handoff. The blind limits apply to those checks too.\n'
  fi
  case "$kind" in
    spec) printf 'Use change branch \x60%s\x60 for the proposal, specs, contracts, design and plan unless the task names a prime branch.\n' "$task" ;;
    tests) printf 'Base your worktree on change branch \x60%s\x60 (or its named prime). Use \x60%s-tests\x60 and keep blind tests in \x60.orchestrator/%s/tests/\x60 until promotion.\n' "$task" "$task" "$task" ;;
    code) printf 'Base your worktree on change branch \x60%s\x60 (or its named prime). Use \x60%s-code-<implementation task>\x60.\n' "$task" "$task" ;;
    verify) printf 'Use the named code branch in a fresh worktree. When using the blind harness, bring in only \x60.orchestrator/%s/tests\x60 from \x60%s-tests\x60 without merging. Run the named groups and leave no commits or pushes.\n' "$task" "$task" ;;
    review)
      printf 'Use a read-only worktree from the branch under review. Do not edit, commit or push.\n'
      case "$review_phase" in
        code) printf 'Follow \x60%s/references/code-rules.md\x60.\n' "$skill" ;;
        '') printf 'For code reviews, follow \x60%s/references/code-rules.md\x60.\n' "$skill" ;;
      esac ;;
    generic) printf 'Use the branch and write permissions given in the task section. Project data deletion requires explicit user approval of the listed targets before any deletion.\n' ;;
  esac
  case "$kind" in
    code) printf 'Follow \x60%s/references/code-rules.md\x60.\n' "$skill" ;;
  esac
  case "$kind" in
    code|tests|verify|generic) printf 'Pass long builds, test runs and diffs through \x60bash "%s/scripts/squeeze.sh"\x60. Report paths and short excerpts.\n' "$skill" ;;
  esac
}

print_blind_limits() {
  printf '\n### Blind limits\n\nProject mode: %s.\n' "${blind:-instructed}"
  [ "$blind" != off ] || return 0
  case "$kind:$review_phase" in
    tests:|review:tests) printf 'Read only the listed behavior documents, proposal, specs, contracts and test infrastructure. Do not read design.md, tasks.md or code.\n' ;;
    code:|review:code) printf 'Do not read or write tests, read test documents or receive the tests branch. Use only the behavior excerpts supplied for mixed documents.\n' ;;
    review:) printf 'Take the side under review. Tests reviewers follow the tests worker reading limits. Code reviewers follow the code worker reading limits.\n' ;;
  esac
  [ "$kind" != review ] || printf 'Apply the listed context allowlist for your phase.\n'
  case "$kind:$review_phase" in
    code:|review:code) printf '%s\n' "$fields" | awk -F '\t' '
      $2 == "string" && ($1 ~ /^\/tests\/test_paths\/[0-9]+$/ || $1 ~ /^\/tests\/test_docs\/[0-9]+\/path$/) {
        print "- Restricted on the code side: " $3
      }' ;;
  esac
}

write_spec() {
  printf '## Task %s\n\n**From** %s\n**To** %s\n' "$task" "${sender:-The sending orchestrator}" "${receiver:-$kind worker}"
  print_scope
  print_blind_limits
  printf '\n### How to report\n\nStart messages up with \x60[%s]\x60, then the status. Send one closing report with a three-sentence summary, evidence, modified files and any blockers or open questions. Send questions and escalations to the sender.\n' "$task"
  case "$kind" in
    review) printf 'Order findings by blocker, major and minor. Give path:line or requirement, the rule or scenario affected and a proposed fix. Return them to the sender for placement in reports/tasks/%s/review-<phase>-<round>.md.\n' "$task" ;;
    verify) printf 'Give raw test results to the sender only.\n' ;;
  esac
  printf '\n<!-- BEGIN TASK SECTION -->\n\n'
  cat "$skill/templates/specs/$kind.md"
  printf '\n<!-- END TASK SECTION -->\n'
}

if [ -n "$out" ]; then
  (set -o noclobber; write_spec > "$out")
else
  write_spec
fi
