# shellcheck shell=bash
# Sourced by the Bash PreToolUse hooks. shell_shape prints a command's shell
# structure: heredoc bodies and quoted strings dropped (they are text, not shell),
# newlines turned to `;`. A rule that matches on it never fires on a word inside a
# commit message, a PR body, or a script fed through a heredoc.
shell_shape() { # command
  printf '%s\n' "$1" | awk '
    term != "" { if ($0 ~ "^[ \t]*" term "[ \t]*$") term = ""; next }
    {
      print
      if (match($0, /(^|[^<])<<-?[ \t]*["'\'']?[A-Za-z_][A-Za-z0-9_]*/)) {
        t = substr($0, RSTART, RLENGTH); sub(/^[^<]?<<-?[ \t]*["'\'']?/, "", t); term = t
      }
    }' | tr '\n' ';' | sed -e "s/'[^']*'//g" -e 's/"[^"]*"//g'
}
