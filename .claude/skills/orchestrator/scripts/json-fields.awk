# Read JSON as tab-separated path, type and value. Array indices start at zero.
# Consumers match complete paths so a nested field cannot stand in for a top-level field.
function fail() {
  failed = 1
  print "Invalid JSON near character " pos > "/dev/stderr"
  exit 1
}
function space() { while (substr(json, pos, 1) ~ /[ \r\n\t]/) pos++ }
function token(    rest, raw) {
  space()
  rest = substr(json, pos)
  if (!match(rest, /^"([^"\\[:cntrl:]]|\\(["\\\/bfnrt]|u[[:xdigit:]][[:xdigit:]][[:xdigit:]][[:xdigit:]]))*"/)) fail()
  pos += RLENGTH
  raw = substr(rest, 2, RLENGTH - 2)
  return raw
}
# The Orca wrapper asks for a compact receipt instead of the tab-separated stream.
function receipt_slot(key, first,    recovery) {
  recovery = key ~ /^(next|failedStage|stage|warning|warnings|keepOpenByDefault|autoReleaseAt|recovery|setup|effects|residualResources)$/
  if (recovery ||
      (first != "{" && first != "[" &&
       key ~ /^(ok|id|dispatchId|dispatch|taskId|task|terminal|handle|state|status|stopReason|outcome|delivery|messageId|worktree|branch|automationId|code|message)$/ &&
       ordinary++ < 14))
    return ++receipt_count
  return 0
}
function value(path, name,    first, last, idx, key, rest, raw, start, slot) {
  space()
  first = substr(json, pos, 1)
  if (compact) {
    start = pos
    slot = receipt_slot(name, first)
  }
  if (first == "{" || first == "[") {
    last = first == "{" ? "}" : "]"
    if (!compact) printf "%s\t%s\t\n", path, first
    pos++
    space()
    idx = 0
    if (substr(json, pos, 1) != last) {
      while (1) {
        if (first == "{") {
          key = token()
          gsub(/~/, "~0", key)
          gsub(/\//, "~1", key)
          space()
          if (substr(json, pos++, 1) != ":") fail()
        } else key = idx++
        value(path "/" key, key)
        space()
        if (substr(json, pos, 1) != ",") break
        pos++
      }
    }
    if (substr(json, pos++, 1) != last) fail()
  } else if (first == "\"") {
    raw = token()
    if (!compact) printf "%s\tstring\t%s\n", path, raw
  } else {
    rest = substr(json, pos)
    if (!match(rest, /^(true|false|null|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?)/)) fail()
    if (!compact) printf "%s\tliteral\t%s\n", path, substr(rest, 1, RLENGTH)
    pos += RLENGTH
  }
  if (slot) {
    raw = substr(json, start, pos - start)
    gsub(/[ \t]*[\r\n][ \t\r\n]*/, " ", raw)
    if (length(raw) > 160) raw = substr(raw, 1, 157) "..."
    receipt[slot] = name "=" raw
  }
}
{ json = json $0 "\n" }
END {
  sub(/^\357\273\277/, "", json)
  pos = 1
  value("")
  space()
  if (pos <= length(json)) fail()
  if (compact)
    for (i = 1; i <= receipt_count; i++) printf "%s%s", (i == 1 ? "" : " "), receipt[i]
}
