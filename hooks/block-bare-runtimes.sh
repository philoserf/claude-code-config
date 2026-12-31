#!/usr/bin/env bash
# PreToolUse hook (Bash): block bare `python`, `python3`, `pip`, `pip3`, and `npx` in
# command position. This is a uv and bunx house (see ~/.claude/CLAUDE.md, Environment):
# `uv run`, `uv run --script`, `uvx`, and `bunx` are the runtimes. The rule is mechanical,
# so it lives here rather than as prose the model may skip. Exit 2 blocks the call and
# feeds stderr to the model. Fail-open: missing jq or an unparsable payload lets it through.

payload=$(cat)
cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -z "$cmd" ] && exit 0

# Also `gofmt -w` and `gofumpt -w` in a repo with a golangci-lint config, whose own
# formatters they can disagree with (rules/go.md). Calls that only read pass, as does a
# repo with no config, such as a fork whose CI runs gofmt. Matched on the command's
# structure, since commit messages and searches about Go name both.
shape=$(printf '%s\n' "$cmd" | awk -f "$(dirname "$0")/lib/shape.awk" 2>/dev/null)
write='(^|[;&|(])[[:space:]]*(gofmt|gofumpt)([[:space:]][^;&|()]*)?[[:space:]]--?w([[:space:];&|)]|$)'
if [[ $shape =~ $write ]]; then
  tool=${BASH_REMATCH[2]}
  before=${shape%%"${BASH_REMATCH[0]}"*}
  # The directory it runs in, after any `cd` before it.
  dir=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)
  target=$(printf '%s' "$before" | grep -oE '(^|[;&|(])[[:space:]]*cd[[:space:]]+[^[:space:];&|)]+' | tail -1 | sed -E 's/.*cd[[:space:]]+//')
  target=${target/#\~/$HOME}
  case "$target" in
    '') ;;
    /*) dir=$target ;;
    *) dir="$dir/$target" ;;
  esac
  while [ -n "$dir" ] && [ "$dir" != / ] && [ "$dir" != . ]; do
    for config in "$dir"/.golangci.yml "$dir"/.golangci.yaml "$dir"/.golangci.toml "$dir"/.golangci.json; do
      [ -e "$config" ] || continue
      echo "Blocked: $tool -w. Format this repo with golangci-lint fmt ./..., which reads its settings." >&2
      exit 2
    done
    dir=$(dirname "$dir")
  done
fi

# Command position only: line start, after a separator, or inside $( ). `uv run python`
# and `command -v python3` are not in command position and pass.
hit=$(printf '%s\n' "$cmd" \
  | grep -oE '(^|[;&|(]|\$\()[[:space:]]*(python3?|pip3?|npx)([[:space:]]|$)' \
  | head -1 | tr -d ' ;&|($\n')
[ -z "$hit" ] && exit 0

case "$hit" in
  npx) echo "Blocked: bare npx. Run one-off JS tools with bunx." >&2 ;;
  *) echo "Blocked: bare $hit. Run scripts with uv run (PEP 723: uv run --script), tools with uvx, and an interpreter with uv run python." >&2 ;;
esac
exit 2
