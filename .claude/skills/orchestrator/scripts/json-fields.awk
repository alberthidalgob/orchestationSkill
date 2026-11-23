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
function value(path,    first, last, idx, key, rest, raw) {
  space()
  first = substr(json, pos, 1)
  if (first == "{" || first == "[") {
    last = first == "{" ? "}" : "]"
    printf "%s\t%s\t\n", path, first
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
        value(path "/" key)
        space()
        if (substr(json, pos, 1) != ",") break
        pos++
      }
    }
    if (substr(json, pos++, 1) != last) fail()
  } else if (first == "\"") {
    raw = token()
    printf "%s\tstring\t%s\n", path, raw
  } else {
    rest = substr(json, pos)
    if (!match(rest, /^(true|false|null|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?)/)) fail()
    printf "%s\tliteral\t%s\n", path, substr(rest, 1, RLENGTH)
    pos += RLENGTH
  }
}
{ json = json $0 "\n" }
END {
  pos = 1
  value("")
  space()
  if (pos <= length(json)) fail()
}
