#!/usr/bin/env bash
# shellcheck disable=SC2016  # sed and grep patterns hold a literal $, on purpose
# PreToolUse hook (Bash): refuse four command shapes the tool shell punishes. The
# first three are rules in CLAUDE.md, Environment, that prose failed to stop.
#
#   1. A working directory that drifted. The tool shell keeps a `cd` that ends
#      inside the session's working directories, so every later command runs
#      somewhere else, and so do the user's own `!` commands. When the call's cwd
#      is not the directory the session started in (the first cwd its transcript
#      records), only a command that starts with `cd` passes, so the next call can
#      go back. A cwd inside a linked git worktree (EnterWorktree, a worktree
#      subagent) is there on purpose and is exempt.
#   2. A zsh glob qualifier such as `*(/)` or `*(D)`. The tool shell has
#      nobareglobqual on, so the qualifier is a bad pattern, not a filter.
#   3. `sed EXPR -i '' FILE`. BSD sed stops reading options at the expression, so
#      `-i` is a file name: sed prints the edited text and leaves the file alone.
#      `sed -e EXPR -i '' FILE` is fine, since -e takes the expression.
#   4. `$var:word`, as in `git show $sha:content/x.md`. zsh reads `:c` as a history
#      modifier, in double quotes too, and drops it: `<sha>ontent/x.md`. Only the
#      letters zsh acts on count, and only with a letter after them, so a modifier
#      used on purpose (`$f:t`, `$f:h/x`, `$f:t:r`) passes.
#
# Not refused: a command whose exit status is a probe's (a loop ending in a test, a
# trailing `grep -c`). Replayed over a week of sessions, such a rule blocked 72
# calls, of which 10 had reported a false failure: the block cost more than the
# confusion it saved.
#
# Quoted strings and heredoc bodies are text, not shell, and are dropped before the
# rules look; rule 4 alone reads double-quoted text. Exit 2 blocks the call and feeds stderr to the model. Fail-open:
# missing jq or an unparsable payload lets the call through.

payload=$(cat)
cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -z "$cmd" ] && exit 0

# Shell structure only: strings, comments, arithmetic and heredoc bodies removed.
shape=$(printf '%s\n' "$cmd" | awk -f "$(dirname "$0")/lib/shape.awk" 2>/dev/null) || exit 0

block() { echo "Blocked: $1" >&2; exit 2; }

# Rule 1: the session's directory drifted. Needs the call's cwd and a transcript;
# grep -m1 stops at the first cwd, near the top, however long the transcript.
cwd=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)
transcript=$(printf '%s' "$payload" | jq -r '.transcript_path // empty' 2>/dev/null)
if [ -n "$cwd" ] && [ -f "$transcript" ]; then
  start=$(grep -m1 '"cwd":"' "$transcript" | jq -r '[.. | objects | .cwd? | strings] | first // empty' 2>/dev/null)
  if [ -n "$start" ] && [ "$cwd" != "$start" ] &&
     ! printf '%s' "$shape" | grep -qE '^[[:space:]]*cd([[:space:]]|;|$)' &&
     [ "$(git -C "$cwd" rev-parse --absolute-git-dir 2>/dev/null)" = \
       "$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" ]; then
    block "the working directory drifted from $start to $cwd: a bare \`cd\` earlier in the session persisted, and every command since, the user's \`!\` commands too, runs there. Go back first with \`cd '$start'\`, and from then on run a \`cd\` in a subshell, \`(cd DIR && …)\`, or name the target: \`git -C DIR\`, \`task -d DIR\`, absolute paths."
  fi
fi

# Rule 2. The shape has arithmetic reduced to `_`, so `2*(3+4)` never reaches it.
if printf '%s' "$shape" | grep -qE '[*?]\([^()[:space:]|;&]*\)'; then
  block "\`*(…)\` is a zsh glob qualifier, and the tool shell has nobareglobqual on, so it is a bad pattern here, not a filter. Use find (\`find DIR -mindepth 1 -maxdepth 1 -type d\`) or a plain glob."
fi

# Rule 3. Strings become Q, so an expression counts as an argument. W is a word; an
# option ending in e or f takes the word after it.
marked=$(printf '%s\n' "$cmd" | awk -v mark=Q -f "$(dirname "$0")/lib/shape.awk" 2>/dev/null) || exit 0
W='[^[:space:];&|()<>]'
if printf '%s' "$marked" | grep -qE "(^|[;&|({]|(^|[[:space:]])(do|then|else|xargs|sudo)[[:space:]])[[:space:]]*(/usr/bin/)?sed([[:space:]]+(-$W*[ef][[:space:]]+$W+|-$W*[^[:space:];&|()<>ef]))*[[:space:]]+[^[:space:];&|()<>-]$W*([[:space:]]+$W+)*[[:space:]]+-[En]*i"; then
  block "\`-i\` comes after sed's expression, so BSD sed takes it as a file name and leaves the file unchanged. Put it first: \`sed -i '' 's/a/b/' FILE\`."
fi

# Rule 4.
expanded=$(printf '%s\n' "$cmd" | awk -v keepdq=1 -f "$(dirname "$0")/lib/shape.awk" 2>/dev/null) || exit 0
hit=$(printf '%s' "$expanded" | grep -oE '\$([A-Za-z_][A-Za-z0-9_]*|[0-9]):[acehlqrstuAPQ][A-Za-z_]+' | head -1)
if [ -n "$hit" ]; then
  name=${hit%%:*}; name=${name#\$}
  block "zsh reads the \`:\` in \`$hit\` as a modifier and drops the letter after it, in double quotes too. Brace the name: \`\${$name}:${hit#*:}\`."
fi

exit 0
