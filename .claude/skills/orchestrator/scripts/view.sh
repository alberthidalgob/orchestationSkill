#!/usr/bin/env bash
# view.sh: extract the behavior sections of a mixed Markdown document (references/project-onboarding.md).
#
#   view.sh <document> <heading>... > <sub folder>/views/<id>/<name>.md
#
# Pass the exact heading titles from tests.test_docs[].visible_sections. The view keeps
# the selected headings and their directly owned lines in document order. List subheadings
# separately to include them. Missing or repeated titles are errors and print no view.
# Only bash and awk. Newlines are normalized to LF.

[ "$#" -ge 2 ] || { echo "usage: view.sh <document> <heading>..." >&2; exit 2; }
doc=${1%$'\r'}; shift
[ -f "$doc" ] && [ -r "$doc" ] || { printf 'view.sh: cannot read %s\n' "$doc" >&2; exit 1; }

LC_ALL=C awk '
function emit(line) {
  if (visible) output[++lines] = line
}
function flush_paragraph(    i) {
  for (i = 1; i <= pending; i++) emit(paragraph[i])
  pending = 0
  title = ""
}
function select_heading(heading) {
  visible = heading in wanted
  if (visible) seen[heading]++
}
BEGIN {
  for (i = 2; i < ARGC; i++) {
    heading = ARGV[i]
    sub(/\r$/, "", heading)
    if (heading == "") {
      print "view.sh: empty heading" > "/dev/stderr"
      invalid = 1
    }
    if (!(heading in wanted)) requested[++count] = heading
    wanted[heading] = 1
  }
  ARGC = 1
  if (invalid) exit 1
}
{
  sub(/\r$/, "")
  if (NR == 1) sub(/^\357\273\277/, "")
  line = $0
  sub(/^ ? ? ?/, "", line)
  if (fence != "") {
    emit($0)
    if (substr(line, 1, 1) == fence && match(line, /^(`+|~+)[[:blank:]]*$/)) {
      sub(/[[:blank:]]+$/, "", line)
      if (length(line) >= fence_length) fence = ""
    }
    next
  }
  if (comment || line ~ /^<!--/) {
    flush_paragraph()
    emit($0)
    comment = line !~ /-->/
    next
  }
  if (match(line, /^(```+|~~~+)/) &&
      (substr(line, 1, 1) == "~" || index(substr(line, RLENGTH + 1), "`") == 0)) {
    flush_paragraph()
    fence = substr(line, 1, 1)
    fence_length = RLENGTH
    emit($0)
    next
  }
  if (line ~ /^#{1,6}([[:blank:]]|$)/) {
    flush_paragraph()
    sub(/[[:blank:]]+#+[[:blank:]]*$/, "", line)
    sub(/^#+[[:blank:]]*/, "", line)
    sub(/[[:blank:]]+$/, "", line)
    select_heading(line)
    emit($0)
    next
  }
  # A Setext underline turns the preceding paragraph into a heading.
  if (pending && line ~ /^(=+|-+)[[:blank:]]*$/) {
    select_heading(title)
    flush_paragraph()
    emit($0)
    next
  }
  if (line ~ /^[^[:blank:]]/ && line !~ /^(>|<|[-+*][[:blank:]]|[0-9]+[.)][[:blank:]]|([-*_][[:blank:]]*){3,}$)/) {
    paragraph[++pending] = $0
    sub(/[[:blank:]]+$/, "", line)
    title = title (pending == 1 ? "" : " ") line
    next
  }
  flush_paragraph()
  emit($0)
}
END {
  if (invalid) exit 1
  flush_paragraph()
  for (i = 1; i <= count; i++) {
    heading = requested[i]
    if (seen[heading] == 1) continue
    printf "view.sh: %s heading: %s\n", seen[heading] ? "ambiguous" : "missing", heading > "/dev/stderr"
    invalid = 1
  }
  if (invalid) exit 1
  for (i = 1; i <= lines; i++) print output[i]
}' - "$@" < "$doc"
