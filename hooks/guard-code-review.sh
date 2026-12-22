#!/usr/bin/env bash
# PreToolUse hook (Skill): refuse `code-review 216` when the session's repo has no
# such pull request. The skill looks a bare number up in the session's directory, so
# from another repo it starts its reviewers and finds nothing to review.
#
# Only the target counts: the first word that is not a level or a flag. A number that
# does exist here passes, though another repo's may have been meant.
#
# Exit 2 blocks the call and feeds stderr to the model. Fail-open: missing jq or gh,
# an unparsable payload, or a GitHub that cannot be reached lets the call through.

payload=$(cat)
skill=$(printf '%s' "$payload" | jq -r '.tool_input.skill // empty' 2>/dev/null) || exit 0
[ "$skill" = code-review ] || exit 0
args=$(printf '%s' "$payload" | jq -r '.tool_input.args // empty' 2>/dev/null) || exit 0
cwd=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)

target=""
read -r -d '' -a words <<<"$args"
i=0
while [ "$i" -lt "${#words[@]}" ]; do
  case "${words[$i]}" in
    --max-findings) i=$((i + 1)) ;;
    -* | low | medium | high | xhigh | max | ultra) ;;
    *) target="${words[$i]#\#}"; break ;;
  esac
  i=$((i + 1))
done
case "$target" in '' | *[!0-9]*) exit 0 ;; esac

err=$( (cd "${cwd:-.}" && gh pr view "$target" --json number) 2>&1 >/dev/null) && exit 0
case "$err" in
  *"Could not resolve to a PullRequest"* | *"not a git repository"*)
    echo "Blocked: this session's directory (${cwd:-unknown}) has no pull request $target. Pass the pull request's full URL, and the path of a checkout of its branch." >&2
    exit 2 ;;
esac
exit 0
