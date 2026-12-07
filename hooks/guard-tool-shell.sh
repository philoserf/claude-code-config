#!/usr/bin/env bash
# shellcheck disable=SC2016  # sed and grep patterns hold a literal $, on purpose
# PreToolUse hook (Bash): refuse two command shapes the zsh tool shell punishes,
# each one a rule in CLAUDE.md, Environment, that prose failed to stop.
#
#   1. A working directory that drifted. The tool shell keeps a `cd` that ends
#      inside the session's working directories, so every later command runs
#      somewhere else, and so do the user's own `!` commands. When the call's cwd
#      is not the directory the session started in (the first cwd its transcript
#      records), only a command that starts with `cd` passes, so the next call can
#      go back. A worktree session (EnterWorktree) moves on purpose and is exempt.
#   2. A zsh glob qualifier such as `*(/)` or `*(D)`. The tool shell has
#      nobareglobqual on, so the qualifier is a bad pattern, not a filter.
#
# Not refused: a command whose exit status is a probe's (a loop ending in a test, a
# trailing `grep -c`). Replayed over a week of sessions, such a rule blocked 72
# calls, of which 10 had reported a false failure: the block cost more than the
# confusion it saved.
#
# Quoted strings and heredoc bodies are text, not shell, and are dropped before the
# rules look. Exit 2 blocks the call and feeds stderr to the model. Fail-open:
# missing jq or an unparsable payload lets the call through.

payload=$(cat)
cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -z "$cmd" ] && exit 0

# Shell structure only: heredoc bodies and quoted strings removed, newlines as `;`.
# shellcheck source-path=SCRIPTDIR source=lib/shape.sh
. "$(dirname "$0")/lib/shape.sh"
shape=$(shell_shape "$cmd")

block() { echo "Blocked: $1" >&2; exit 2; }

# Rule 1: the session's directory drifted. Needs the call's cwd and a transcript.
cwd=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)
transcript=$(printf '%s' "$payload" | jq -r '.transcript_path // empty' 2>/dev/null)
if [ -n "$cwd" ] && [ -f "$transcript" ] && ! grep -q '"name":"EnterWorktree"' "$transcript"; then
  start=$(grep -m1 -o '"cwd":"[^"]*"' "$transcript" | sed 's/^"cwd":"//; s/"$//')
  if [ -n "$start" ] && [ "$cwd" != "$start" ] &&
     ! printf '%s' "$shape" | grep -qE '^[[:space:]]*cd([[:space:]]|;|$)'; then
    block "the working directory drifted from $start to $cwd: a bare \`cd\` earlier in the session persisted, and every command since, the user's \`!\` commands too, runs there. Go back first with \`cd $start\`, and from then on run a \`cd\` in a subshell, \`(cd DIR && …)\`, or name the target: \`git -C DIR\`, \`task -d DIR\`, absolute paths."
  fi
fi

# Rule 2. Arithmetic `$(( … ))` is no glob, so it goes first.
noarith=$(printf '%s' "$shape" | sed 's/\$((.*))//g')
if printf '%s' "$noarith" | grep -qE '[*?]\([^()[:space:]|;&]*\)'; then
  block "\`*(…)\` is a zsh glob qualifier, and the tool shell has nobareglobqual on, so it is a bad pattern here, not a filter. Use find (\`find DIR -mindepth 1 -maxdepth 1 -type d\`) or a plain glob."
fi

exit 0
