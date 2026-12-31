#!/usr/bin/env bash
# PreToolUse hook (Write, Edit) and PostToolUse hook (Bash): code is written with its
# rules in context.
#
# A rule in rules/ with `paths:` loads when a matching file is Read. Creating a file with
# Write doesn't load it, nor does writing through the shell, and a compaction drops the
# ones that had loaded. Over the farport session (2026-12-29 to 31) most of the Go was
# written that way, with the Go rules out of sight.
#
# So the test is whether the rules are loaded, not which tool writes. The transcript
# records each rule as it loads. Reading the rule file itself counts too, which is the way
# out when there is no matching file to Read yet.
#
# Write and Edit name their file, so they are refused beforehand. What a shell command
# will write can't be told from its text (a first version tried, and a review found ten
# ways to fool it), so Bash is checked afterwards against `changedFiles`, the list Claude
# Code itself makes of what the command changed. `bashEditDiffEnabled` in settings.json
# keeps that list coming in every mode; without it, Bash goes unchecked.
#
# Which rules cover a file comes from their own `"**/*.EXT"` lines, so there is no list
# here to keep in step. A file outside a git repository is scratch work, and passes.
#
# Exit 2 refuses the call, or after a Bash call reports to the model; stderr says why.
# Fail-open: missing jq, an unparsable payload, or no transcript lets the call through, as
# does a subagent, whose transcript is not the one the payload names.

payload=$(cat)
field() { printf '%s' "$payload" | jq -r "$1 // empty" 2>/dev/null; }

case "$(field .tool_name)" in
  Write | Edit) files=$(field .tool_input.file_path) ;;
  Bash) files=$(field '.tool_response.bashEditDiff | ((.changedFiles // []) - (.deletedFiles // []))[]') ;;
  *) exit 0 ;;
esac
[ -n "$files" ] || exit 0

transcript=$(field .transcript_path)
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

in_repo() { # file, whose directory may not exist yet
  local dir
  dir=$(dirname "$1")
  while [ ! -d "$dir" ] && [ "$dir" != / ] && [ "$dir" != . ]; do dir=$(dirname "$dir"); done
  git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1
}

# The part of the transcript still in context.
since=$(grep -n '"subtype":"compact_boundary"' "$transcript" | tail -1 | cut -d: -f1)
loaded() { # rule file name
  tail -n "+${since:-1}" "$transcript" | grep -qE \
    "\"type\":\"nested_memory\",\"path\":\"[^\"]*/rules/$1\"|\"name\":\"Read\",\"input\":\{\"file_path\":\"[^\"]*/rules/$1\""
}

unread=""
missing=""
while IFS= read -r file; do
  while read -r ext rule; do
    case "$file" in *."$ext") ;; *) continue ;; esac
    loaded "$rule" && continue
    in_repo "$file" || break
    case "$unread " in *" $file "*) ;; *) unread="$unread $file" ;; esac
    case "$missing " in *"/$rule "*) ;; *) missing="$missing $rules/$rule" ;; esac
  done <<< "$covers"
done <<< "$files"
[ -n "$missing" ] || exit 0

why="the rules for such files aren't in context. They load when a matching file is Read, not when one is written, and a compaction drops them."
if [ "$(field .tool_name)" = Bash ]; then
  echo "That command changed$unread, and $why Read these with the Read tool now, then bring the change in line with them:$missing" >&2
else
  echo "Blocked: this writes$unread, and $why Read these with the Read tool, then run this again:$missing" >&2
fi
exit 2
