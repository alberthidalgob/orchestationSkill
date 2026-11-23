#!/usr/bin/env bash
# squeeze.sh: shorten a long build log, test log or diff before it enters a session's context
# (references/context.md, "Long output").
#
#   <command> 2>&1 | squeeze.sh [--diff] [--out <folder>] [--max <lines>]; echo "exit: ${PIPESTATUS[0]}"
#   squeeze.sh <file> [--diff] [--out <folder>] [--max <lines>]
#
# Output of at most --max lines (default 80) passes through unchanged. Longer output is saved
# whole to <folder>/<time>.log and printed squeezed, with that path at the top and the bottom,
# so the session can read more of it (sed -n '<from>,<to>p' <path>) when the excerpt is not enough.
#   log    keeps errors and failures, stack traces and summary lines, each with 2 lines of
#          context; warnings once each, with how many times they came; the last 5 lines.
#          Every kept line starts with its line number in the saved file.
#   --diff keeps every file header, at most 5 hunks per file, 40 lines per hunk and 30 files,
#          and 1 line of context around each change; it says what it left out.
# Never squeeze search output (grep, find, rg): every line of it is a result.
# <folder>: --out, else state/out of the orchestrator folder you are in, else
# $TMPDIR/orchestrator-out (a worker's worktree is never written to). Always exits 0.

usage() { echo "usage: squeeze.sh [<file>|-] [--diff] [--out <folder>] [--max <lines>]" >&2; exit 2; }
src="-"; mode=log; out=""; max=80
while [ $# -gt 0 ]; do
  case "$1" in
    --diff) mode=diff; shift ;;
    --out) [ $# -ge 2 ] || usage; out=$2; shift 2 ;;
    --max) [ $# -ge 2 ] || usage; max=$2; shift 2 ;;
    -h|--help) usage ;;
    *) src=$1; shift ;;
  esac
done
case "$max" in ''|*[!0-9]*) usage ;; esac

tmp=$(mktemp 2>/dev/null || echo "${TMPDIR:-/tmp}/squeeze.$$")
if [ "$src" = "-" ]; then cat > "$tmp"; else
  [ -f "$src" ] || { echo "squeeze.sh: no such file: $src" >&2; rm -f "$tmp"; exit 2; }
  cat "$src" > "$tmp"
fi
n=$(wc -l < "$tmp" | tr -d ' ')
if [ "$n" -le "$max" ]; then cat "$tmp"; rm -f "$tmp"; exit 0; fi

if [ -z "$out" ]; then
  if [ -f .orchestrator.json ] && [ -d state ]; then out=state/out
  else out="${TMPDIR:-/tmp}/orchestrator-out"; fi
fi
mkdir -p "$out" 2>/dev/null
full="$out/$(date +%Y%m%d-%H%M%S)-$$.log"
if mv "$tmp" "$full" 2>/dev/null || cp "$tmp" "$full" 2>/dev/null; then rm -f "$tmp" 2>/dev/null; else full=$tmp; fi

echo "squeeze: $n lines, squeezed; full output: $full"
if [ "$mode" = log ]; then
  tr -d '\r' < "$full" | awk '
    { line[NR] = $0; l = tolower($0) }
    l ~ /(error|exception)s?([^a-z]|$)/ || l ~ /(^|[^a-z])(err!|fail|failed|failure|failures|failing|exception|panic|fatal|traceback|assert|assertion|segmentation fault|killed)([^a-z]|$)/ { want[NR] = 2; next }
    /^[ \t]+at [^ ]/ || /^[ \t]*File ".*", line [0-9]+/ || /^[ \t]+[^ \t]+\.(java|py|js|mjs|ts|tsx|go|rs|cs|kt|rb|php|c|cpp|h):[0-9]+/ || /^goroutine [0-9]+/ || /^Caused by:/ {
      frames++; if (frames <= 15) want[NR] = 1; next }
    { frames = 0 }
    l ~ /(^|[^a-z])(warn|warning|warnings|deprecated)([^a-z]|$)/ {
      k = l; gsub(/[0-9]+/, "#", k); gsub(/[ \t]+/, " ", k)
      if (k in first) count[first[k]]++; else { first[k] = NR; count[NR] = 1; warn[NR] = 1 }
      next }
    l ~ /(passed|failed|skipped|pending|succeeded|tests? run|ran [0-9]+ tests?|[0-9]+ (tests?|examples?|specs?|suites?)|total|summary|elapsed|finished in|build (succeeded|failed|successful)|exit (code|status))/ { want[NR] = 2 }
    END {
      for (i = 1; i <= NR; i++) {
        if (want[i] >= 2) { for (j = i - 2; j <= i + 2; j++) if (j >= 1 && j <= NR) keep[j] = 1 }
        else if (want[i] > 0 || warn[i]) keep[i] = 1
      }
      for (i = NR - 4; i <= NR; i++) if (i >= 1) keep[i] = 1
      last = 0; shown = 0
      for (i = 1; i <= NR; i++) {
        if (!keep[i]) continue
        if (i > last + 1) printf "  … lines %d-%d left out\n", last + 1, i - 1
        s = sprintf("%d: %s", i, line[i])
        if (warn[i] && count[i] > 1) s = s sprintf("   [×%d]", count[i])
        print s; last = i; shown++
        if (shown >= 300) { printf "  … stopped at 300 kept lines; the rest is in the full output\n"; break }
      }
    }'
else
  tr -d '\r' < "$full" | awk '
    function flush() { if (skipped_hunks) printf "  … %d more hunks in this file left out\n", skipped_hunks; skipped_hunks = 0 }
    /^diff --git / { flush(); files++; hunks = 0; inhunk = 0
      if (files > 30) { extra_files++; skipfile = 1; next } skipfile = 0; print; next }
    skipfile { next }
    /^@@/ { hunks++; inhunk = 1; hl = 0; ctx = ""; after = 0; gap = 0
      if (hunks > 5) { skipped_hunks++; skiphunk = 1; next } skiphunk = 0; print; next }
    !inhunk { print; next }
    skiphunk { next }
    {
      hl++
      if (hl > 40) { if (hl == 41) print "  … rest of this hunk left out"; next }
      if (substr($0, 1, 1) == " ") {
        if (after > 0) { print; after--; ctx = ""; next }
        if (ctx != "") gap++
        ctx = $0; next
      }
      if (ctx != "") { if (gap) print "  …"; print ctx; ctx = "" }
      gap = 0; print; after = 1
    }
    END { flush(); if (extra_files) printf "  … %d more files left out\n", extra_files }'
fi
echo "squeeze: full output: $full"
exit 0
