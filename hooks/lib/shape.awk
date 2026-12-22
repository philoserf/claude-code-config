# Used by the Bash PreToolUse hooks: prints a command's shell structure, so a rule
# that matches on it never fires on text (a commit message, a PR body, a script fed
# through a heredoc, a comment, arithmetic).
#
#   printf '%s\n' "$cmd" | awk -f lib/shape.awk
#
# One pass, one character at a time, so each construct is read in the state it sits
# in. Dropped: '…', $'…' and "…" strings (escapes honored), a backslash and the
# character after it, # comments, (( … )) and $(( … )) arithmetic (left as `_`), and
# heredoc bodies for <<WORD, <<-WORD, <<'WORD', <<"WORD" and <<\WORD. A <<< here-string
# is kept. Newlines come out as `;`. BSD awk: no gawk extensions.
#
# Two options for rules that need more than the bare structure:
#   -v mark=Q   leave Q where a string was, so a rule can count arguments
#   -v keepdq=1 keep "…" strings, quotes and all, where zsh still expands variables

{ src = src $0 "\n" }

END {
  n = length(src); out = ""; npend = 0; i = 1
  while (i <= n) {
    c = substr(src, i, 1); d = substr(src, i + 1, 1)
    if (c == "\\") { i += 2; continue }
    if (c == "'") {
      j = index(substr(src, i + 1), "'"); i = (j ? i + j + 1 : n + 1); out = out mark; continue
    }
    if (c == "$" && d == "'") {
      i += 2
      while (i <= n && substr(src, i, 1) != "'") i += (substr(src, i, 1) == "\\" ? 2 : 1)
      i++; out = out mark; continue
    }
    if (c == "\"") {
      i++; if (keepdq) out = out "\""
      while (i <= n && substr(src, i, 1) != "\"") {
        if (substr(src, i, 1) == "\\") { i += 2; continue }
        if (keepdq) out = out substr(src, i, 1)
        i++
      }
      i++; out = out (keepdq ? "\"" : mark); continue
    }
    if (c == "#" && (i == 1 || substr(src, i - 1, 1) ~ /[ \t;&|(\n]/)) {
      while (i <= n && substr(src, i, 1) != "\n") i++
      continue
    }
    if (c == "(" && d == "(") {                      # (( … )) and $(( … ))
      depth = 0
      while (i <= n) {
        e = substr(src, i, 1)
        if (e == "(") depth++
        else if (e == ")") { depth--; if (depth == 0) { i++; break } }
        i++
      }
      if (substr(out, length(out), 1) == "$") out = substr(out, 1, length(out) - 1)
      out = out "_"; continue
    }
    if (c == "<" && d == "<" && substr(src, i + 2, 1) == "<") { out = out "<<<"; i += 3; continue }
    if (c == "<" && d == "<") {                       # a heredoc: read its word
      i += 2; strip = 0
      if (substr(src, i, 1) == "-") { strip = 1; i++ }
      while (substr(src, i, 1) ~ /[ \t]/) i++
      q = substr(src, i, 1); w = ""
      if (q == "'" || q == "\"") {
        i++
        while (i <= n && substr(src, i, 1) != q) { w = w substr(src, i, 1); i++ }
        i++
      } else {
        if (q == "\\") i++
        while (i <= n && substr(src, i, 1) ~ /[A-Za-z0-9_]/) { w = w substr(src, i, 1); i++ }
      }
      if (w != "") { npend++; pend[npend] = w; pstrip[npend] = strip }
      out = out " "; continue
    }
    if (c == "\n") {
      out = out ";"; i++
      for (k = 1; k <= npend; k++) {                  # skip each pending body, in order
        while (i <= n) {
          e = index(substr(src, i), "\n")
          line = (e ? substr(src, i, e - 1) : substr(src, i))
          i = (e ? i + e : n + 1)
          if (pstrip[k]) sub(/^\t+/, "", line)
          if (line == pend[k]) break
        }
      }
      npend = 0; continue
    }
    out = out c; i++
  }
  printf "%s", out
}
