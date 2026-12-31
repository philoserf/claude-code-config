#!/usr/bin/env bash
# PreToolUse hook (Bash and Write): refuse to write code before its rules are loaded.
#
# A rule in rules/ with `paths:` loads when a matching file is Read. Creating a file with
# Write doesn't load it, nor does writing through the shell, and a compaction drops the
# ones that had loaded. Over the farport session (2026-12-29 to 31) most of the Go was
# written that way, with the Go rules out of sight.
#
# So the test is whether the rules are loaded, not which tool writes. The transcript
# records each rule as it loads. Reading the rule file itself counts too, which is the way
# out when there is no matching file to Read yet. Edit is left out: it needs a Read first.
#
# Which rules cover a file comes from their own `"**/*.EXT"` lines, so there is no list
# here to keep in step.
#
# What counts as a shell write: a redirect or `tee` to the file, `sed -i` or `perl -i` on
# it, or an inline script that writes files and names it in quotes. A path under a temp
# directory, or one that starts with a variable other than $HOME, passes. So does a
# relative path when the command first goes to a temp directory with `cd`.
#
# Exit 2 blocks the call and feeds stderr to the model. Fail-open: missing jq, an
# unparsable payload, or no transcript lets the call through, as does a subagent, whose
# transcript is not the one the payload names.

payload=$(cat)
field() { printf '%s' "$payload" | jq -r "$1 // empty" 2>/dev/null; }

transcript=$(field .transcript_path) || exit 0
[ -f "$transcript" ] || exit 0
[ -z "$(field .agent_id)" ] || exit 0

rules="$(cd "$(dirname "$0")/../rules" 2>/dev/null && pwd)" || exit 0

# "EXT RULE" for each `"**/*.EXT"` in a rule's frontmatter.
covers=$(awk '
  FNR == 1 { fences = 0 }
  /^---$/ { fences++; next }
  fences == 1 && match($0, /"\*\*\/\*\.[A-Za-z0-9]+"/) {
    n = split(FILENAME, part, "/")
    print substr($0, RSTART + 6, RLENGTH - 7), part[n]
  }' "$rules"/*.md 2>/dev/null)
[ -n "$covers" ] || exit 0
exts=$(printf '%s\n' "$covers" | cut -d' ' -f1 | sort -u | paste -sd'|' -)

shell_writes() { # command -> the files it writes, one to a line
  local shape word
  word="[^][:space:];&|()<>\"']+\\.($exts)"
  # Structure with double-quoted text kept where it could be a path. Any other quoted
  # text (a commit message, a pattern) becomes `_`.
  shape=$(printf '%s\n' "$1" | awk -v keepdq=1 -f "$(dirname "$0")/lib/shape.awk" 2>/dev/null | tr '\n' ' ' |
    awk -F'"' '{ for (i = 1; i <= NF; i++) printf "%s", (i % 2 == 0 && $i ~ /[][:space:];&|()<>]/ ? "_" : $i) }')

  printf '%s\n' "$shape" | grep -oE "(>[|]?|(^|[;&|[:space:]])tee([[:space:]]+-a)?)[[:space:]]*$word([][:space:];&|()<>]|$)"
  printf '%s\n' "$shape" | awk '{ gsub(/[;&|]/, "\n"); print }' |
    grep -E '^[[:space:]]*(sed|perl)[[:space:]](.*[[:space:]])?-[A-Za-z]*i' | grep -oE "$word([[:space:]]|$)"

  if printf '%s' "$1" | grep -qE "Bun\.write|writeFile|write_text|open\([^)]*,[[:space:]]*(mode=)?['\"][wa]"; then
    printf '%s\n' "$1" | grep -oE "['\"]${word}['\"]"
  fi
}

case "$(field .tool_name)" in
  Write) written=$(field .tool_input.file_path) ;;
  Bash) written=$(shell_writes "$(field .tool_input.command)" | sed -E "s/^[;&|[:space:]]*(>[|]?|tee([[:space:]]+-a)?)?[[:space:]]*//; s/[][:space:];&|()<>\"'\`]//g") ;;
  *) exit 0 ;;
esac

# A `cd` to a temp directory, named outright or through a variable set in the command.
temp='["'\'']?/(private/)?(tmp|var)/'
command=$(field .tool_input.command)
in_temp=""
if printf '%s\n' "$command" | grep -qE "(^|[;&(])[[:space:]]*cd[[:space:]]+$temp"; then in_temp=1; fi
for var in $(printf '%s\n' "$command" | grep -oE "[A-Za-z_][A-Za-z0-9_]*=$temp" | cut -d= -f1); do
  if printf '%s\n' "$command" | grep -qE "(^|[;&(])[[:space:]]*cd[[:space:]]+\"?\\$\{?$var([^A-Za-z0-9_]|$)"; then in_temp=1; fi
done

# The part of the transcript still in context.
since=$(grep -n '"subtype":"compact_boundary"' "$transcript" | tail -1 | cut -d: -f1)
loaded() { # rule file name
  tail -n "+${since:-1}" "$transcript" | grep -qE \
    "\"type\":\"nested_memory\",\"path\":\"[^\"]*/rules/$1\"|\"name\":\"Read\",\"input\":\{\"file_path\":\"[^\"]*/\.claude/rules/$1\""
}

while IFS= read -r file; do
  # shellcheck disable=SC2016  # a literal $, in the command's own text
  case "$file" in
    '' | *'*'* | /tmp/* | /private/* | /var/*) continue ;;
    '$HOME'/* | '${HOME}'/*) ;;
    '$'*) continue ;;
    /* | '~'*) ;;
    *) [ -z "$in_temp" ] || continue ;;
  esac

  missing=""
  while read -r ext rule; do
    case "$file" in
      *."$ext") loaded "$rule" || missing="$missing $rules/$rule" ;;
    esac
  done <<< "$covers"

  if [ -n "$missing" ]; then
    echo "Blocked: this writes $file, and the rules for such files aren't in context. They load when a matching file is Read, not when one is written, and a compaction drops them. Read these with the Read tool, then run this again:$missing" >&2
    exit 2
  fi
done <<< "$written"

exit 0
