#!/usr/bin/env bash
# PreToolUse hook (Bash): refuse setting PR_CYCLE_GATED or PR_CYCLE_UNREVIEWED.
# The first is pr-cycle's internal flag that skips the gate; the second ships
# without a review, and its reason is the user's to give, from their own shell.
#
# Recording a review and merging in one command is not refused: after a review
# that ran in earlier calls, `pr-cycle reviewed X && pr-cycle merge N` is the
# documented sequence, and no shape of the command tells it from a review that
# never ran. The auto-mode classifier judges that one.
#
# Only an assignment counts: one starting a command, after `export` or `env`, or
# after another assignment. Words in quotes, heredocs and comments never match, nor
# does a search for the name (`grep PR_CYCLE_GATED=`).
#
# Exit 2 blocks the call and feeds stderr to the model. Fail-open: missing jq or an
# unparsable payload lets the call through.

cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -z "$cmd" ] && exit 0
case "$cmd" in *pr-cycle* | *PR_CYCLE_*) ;; *) exit 0 ;; esac

shape=$(printf '%s\n' "$cmd" | awk -f "$(dirname "$0")/lib/shape.awk" 2>/dev/null) || exit 0

if printf '%s' "$shape" | grep -qE '(^|[;&|({]|(export|env)[[:space:]]|[[:alnum:]_]+=[^[:space:];&|]*[[:space:]])[[:space:]]*PR_CYCLE_(GATED|UNREVIEWED)='; then
  echo "Blocked: PR_CYCLE_GATED skips the gate and PR_CYCLE_UNREVIEWED skips the review. Neither is yours to set: run the gate and the review, or ask the user to run the command from their own shell." >&2
  exit 2
fi

exit 0
