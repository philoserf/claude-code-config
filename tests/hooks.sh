#!/usr/bin/env bash
# shellcheck disable=SC2016  # payload commands are literal text in single quotes, on purpose
# Tests for the PreToolUse hooks in hooks/, through their real interface: a JSON
# payload on stdin, an exit code out (0 lets the call through, 2 blocks it) and,
# on a block, the reason on stderr.
#
# Each hook runs under `bash`, as settings.json runs it, so it gets the BSD grep
# and sed it gets in production. Typing a command at the tool shell is no test of
# a hook: there grep is ugrep, which disagrees on edge cases (see CLAUDE.md).
#
# guard-git-commit.sh's branch rule applies only to repos under $HOME/source, so
# its cases run with HOME pointed at a throwaway directory holding fixture repos.
# That section comes last, since everything after it inherits the fake HOME.
#
# settings.json hands block-pr-fill.sh only commands matching `gh pr create *`.
# The hook does its own matching too, and its cases test that matching on any
# command.
#
# Usage: tests/hooks.sh

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOOKS="$ROOT/hooks"

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s\n         %s\n' "$1" "$2"; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

payload() { # command [cwd] -> the Bash tool's PreToolUse JSON
  jq -n --arg c "$1" --arg d "${2:-$TMP}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}'
}

# run HOOK PAYLOAD: sets CODE and ERR.
run() {
  ERR=$(printf '%s' "$2" | bash "$HOOKS/$1" 2>&1 >/dev/null)
  CODE=$?
}

passes() { # hook command [cwd]
  run "$1" "$(payload "$2" "${3:-}")"
  if [ "$CODE" = 0 ]; then ok "passes: $2"; else bad "passes: $2" "exit $CODE: $ERR"; fi
}

blocks() { # hook command expected-stderr-prefix [cwd]
  run "$1" "$(payload "$2" "${4:-}")"
  if [ "$CODE" = 2 ] && [ "${ERR#"$3"}" != "$ERR" ]; then ok "blocks: $2"
  else bad "blocks: $2" "exit $CODE, stderr: $ERR"; fi
}

fails_open() { # hook raw-stdin label
  run "$1" "$2"
  if [ "$CODE" = 0 ]; then ok "fails open: $3"; else bad "fails open: $3" "exit $CODE: $ERR"; fi
}

echo "block-bare-runtimes.sh"
HOOK=block-bare-runtimes.sh
blocks $HOOK 'python3 x.py'                 'Blocked: bare python3.'
blocks $HOOK 'python -c 1'                  'Blocked: bare python.'
blocks $HOOK 'pip install x'                'Blocked: bare pip.'
blocks $HOOK 'ls; npx biome'                'Blocked: bare npx.'
blocks $HOOK 'cat a | pip3 install -r -'    'Blocked: bare pip3.'
blocks $HOOK 'echo $(python3 -V)'           'Blocked: bare python3.'
blocks $HOOK $'cd /tmp\npython y.py'        'Blocked: bare python.'
blocks $HOOK 'true && python3'              'Blocked: bare python3.'
blocks $HOOK '(python3 -V)'                 'Blocked: bare python3.'
blocks $HOOK 'bunx x || npx x'              'Blocked: bare npx.'
passes $HOOK 'uv run python x.py'
passes $HOOK 'command -v python3'
passes $HOOK 'bunx biome check'
passes $HOOK 'pythonista --help'
passes $HOOK 'git commit -m "drop npx"'
fails_open $HOOK 'not json'                 'unparsable payload'
fails_open $HOOK '{}'                       'no command'

echo
echo "block-pr-fill.sh"
HOOK=block-pr-fill.sh
FILL='Blocked: gh pr create --fill'
blocks $HOOK 'gh pr create --fill'                  "$FILL"
blocks $HOOK 'gh pr create -f'                      "$FILL"
blocks $HOOK 'gh pr create --fill-first'            "$FILL"
blocks $HOOK 'gh pr create --base main --fill-verbose' "$FILL"
blocks $HOOK 'cd repo && gh pr create --fill'       "$FILL"
blocks $HOOK $'git push\ngh pr create --fill'      "$FILL"
blocks $HOOK '(gh pr create -f)'                    "$FILL"
blocks $HOOK 'gh pr create --fill=true'             "$FILL"
passes $HOOK 'gh pr create --title t --body-file b.md'
passes $HOOK 'gh pr create --title t --body b; rm -f b.md'
passes $HOOK 'git commit -m "never gh pr create --fill"'
passes $HOOK 'gh pr view --fill'
fails_open $HOOK 'not json'                         'unparsable payload'
fails_open $HOOK '{}'                               'no command'

echo
echo "guard-tool-shell.sh"
HOOK=guard-tool-shell.sh
DRIFT='Blocked: the working directory drifted'
QUAL='Blocked: `*(…)` is a zsh glob qualifier'

# Rule 1 reads the session's starting directory from its transcript, the first
# cwd it records. A drifted call has a cwd that differs from it.
transcript() { # file start-cwd
  { printf '{"type":"mode","mode":"normal"}\n'; jq -nc --arg d "$2" '{type: "user", cwd: $d}'; } > "$1"
}
drift_payload() { # command cwd transcript
  jq -n --arg c "$1" --arg d "$2" --arg t "$3" \
    '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, transcript_path: $t}'
}
drift() { # expect(blocks|passes) command cwd transcript
  run "$HOOK" "$(drift_payload "$2" "$3" "$4")"
  if [ "$1" = blocks ]; then
    if [ "$CODE" = 2 ] && [ "${ERR#"$DRIFT"}" != "$ERR" ]; then ok "blocks drifted: $2"
    else bad "blocks drifted: $2" "exit $CODE, stderr: $ERR"; fi
  else
    if [ "$CODE" = 0 ]; then ok "passes: $2 (cwd $3)"; else bad "passes: $2 (cwd $3)" "exit $CODE: $ERR"; fi
  fi
}
T1="$TMP/t1.jsonl"; transcript "$T1" /Users/markayers/notes
T2="$TMP/t2.jsonl"; transcript "$T2" '/tmp/my "q" dir'
# A linked worktree, as EnterWorktree or a worktree subagent makes one.
git init -q -b main "$TMP/wtrepo" && git -C "$TMP/wtrepo" -c user.name=t -c user.email=t@e commit -q --allow-empty -m i &&
  git -C "$TMP/wtrepo" worktree add -q "$TMP/wtrepo-wt" -b wt 2>/dev/null
T3="$TMP/t3.jsonl"; transcript "$T3" "$TMP/wtrepo"
# This session, 2026-12-07 on sextant: a `cd` into the skills folder persisted, and
# the next call (the journal read) ran there; so did one into inbox/.
drift blocks "ls journals/; for d in 07 06 05; do cat journals/2026-12-\$d.md; done" /Users/markayers/.local/share/notes-tooling/claude/skills "$T1"
drift blocks 'wc -w inbox/*.md' /Users/markayers/notes/inbox "$T1"
drift passes 'cd /Users/markayers/notes; wc -w inbox/*.md' /Users/markayers/notes/inbox "$T1"
drift passes 'ls journals/' /Users/markayers/notes "$T1"
drift passes 'git status' "$TMP/wtrepo-wt" "$T3"
drift blocks 'git status' "$TMP/wtrepo/sub" "$T3"
drift passes 'ls' '/tmp/my "q" dir' "$T2"
drift passes 'ls' /tmp "$TMP/missing.jsonl"
passes $HOOK '(cd ~/.claude && git status)'

# Rule 2. Three of these failed with "bad pattern" this week (12-04, 12-05, 12-07).
blocks $HOOK 'for r in ~/source/philoserf/*(/); do git -C "$r" log -1; done' "$QUAL"
blocks $HOOK 'ls /Users/markayers/notes/.claude/skills/*(/)' "$QUAL"
blocks $HOOK 'ls -d ~/Library/RexServer/Versions/*(D)' "$QUAL"
passes $HOOK 'echo $(( 2*(3+4) ))'
passes $HOOK "grep -E 'a*(b)' f"
passes $HOOK "find . -name '*(1).md'"
passes $HOOK 'ls ~/source/philoserf/*/'
# From the PR #471 review: text that is not shell, and arithmetic without `$`.
passes $HOOK "echo \"don't\" && grep 'a*(b)' f"
passes $HOOK "git commit -m \"it's fixed\" && rg 'foo?(bar)' ."
passes $HOOK '(( x = 2*(3+4) ))'
passes $HOOK 'for ((i=0; i<n*(2); i++)); do :; done'
passes $HOOK $'cat <<\\EOF > f.md\nDon\'t ls *(/)\nEOF\ngrep \'a*(b)\' f.md'
passes $HOOK $'cat <<-EOF\n\tls *(/)\n\tEOF\nls'
passes $HOOK 'ls # not *(/) a glob'
blocks $HOOK 'echo $((1+1)) ; ls *(/) ; echo $((2))' "$QUAL"
blocks $HOOK $'git commit -m "see <<EOF here"\nls *(/)' "$QUAL"
blocks $HOOK $'echo $((1<<FOO))\nls *(/)' "$QUAL"
blocks $HOOK $'jq . <<<"$x"\nls *(/)' "$QUAL"

fails_open $HOOK 'not json'                         'unparsable payload'
fails_open $HOOK '{}'                               'no command'

echo
echo "guard-pr-cycle.sh"
HOOK=guard-pr-cycle.sh
FLAG='Blocked: PR_CYCLE_GATED skips the gate'

# The flag shapes are this week's: a gate skip tried while shipping eight dependency
# PRs (12-02). Recording a review and merging together is the documented sequence
# after a review, so it passes; the classifier, not this hook, judges whether one ran.
blocks $HOOK 'PR_CYCLE_GATED=1 pr-cycle merge 150'  "$FLAG"
blocks $HOOK 'export PR_CYCLE_UNREVIEWED=deps; pr-cycle ship deps "Deps" b.md' "$FLAG"
passes $HOOK 'pr-cycle reviewed fix-359 && pr-cycle merge 360'
passes $HOOK 'pr-cycle reviewed fix-359'
passes $HOOK 'pr-cycle merge 360'
passes $HOOK "pr-cycle open x 'Title' body.md"
passes $HOOK $'cat > b.md <<\'EOF\'\nThen pr-cycle reviewed it and pr-cycle ship ran.\nEOF\npr-cycle open x T b.md'
passes $HOOK "git commit -m 'block pr-cycle reviewed chained with pr-cycle ship'"
# From the PR #471 review: a search for the name is no assignment; a quoted <<EOF
# must not hide the next line.
passes $HOOK 'gh pr view 1 --json body | grep PR_CYCLE_GATED= ; pr-cycle merge 1'
blocks $HOOK $'git commit -m "see <<EOF here"\nPR_CYCLE_GATED=1 pr-cycle merge 1' "$FLAG"
blocks $HOOK 'A=1 PR_CYCLE_GATED=1 pr-cycle merge 1' "$FLAG"
blocks $HOOK 'env PR_CYCLE_UNREVIEWED=why pr-cycle ship b T body.md' "$FLAG"
passes $HOOK 'ls'
fails_open $HOOK 'not json'                         'unparsable payload'

echo
echo "guard-git-commit.sh"
HOOK=guard-git-commit.sh
CHAIN='Blocked: this commit runs whether or not the check'

# Rule 2, a check chained to the commit by ';' or a newline. $TMP is no repo,
# so rule 1 has nothing to say and only rule 2 decides.
blocks $HOOK 'task; git commit -m x'                "$CHAIN"
blocks $HOOK $'go test ./...\ngit commit -m x'      "$CHAIN"
blocks $HOOK 'task check && git add -u; git commit -m x' "$CHAIN"
blocks $HOOK '(task test); git commit -m x'         "$CHAIN"
blocks $HOOK 'echo $(task check); git commit -m x'  "$CHAIN"
blocks $HOOK 'go test ./...; git commit -m x'       "$CHAIN"
passes $HOOK 'task && git commit -m x'
passes $HOOK 'go test ./... && git add -u && git commit -m x'
passes $HOOK 'git add -u; git commit -m x'
passes $HOOK 'echo task; git commit -m x'
passes $HOOK 'taskset=1; git commit -m x'
passes $HOOK 'git commit -m x; task'

# Rule 1, a commit on the default branch of a repo under ~/source. HOME is the
# physical path: git reports a repo's top level with symlinks resolved, and on
# macOS $TMP sits under the /var -> /private/var link.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=Test \
  GIT_CONFIG_KEY_1=user.email GIT_CONFIG_VALUE_1=t@example.com
FAKE_HOME="$(cd "$TMP" && pwd -P)/home"
repo() { # dir branch
  mkdir -p "$1" && git -C "$1" init -q -b "$2" && git -C "$1" commit -q --allow-empty -m init
}
repo "$FAKE_HOME/source/x" main
repo "$FAKE_HOME/source/trunky" trunk
git -C "$FAKE_HOME/source/trunky" update-ref refs/remotes/origin/trunk HEAD
git -C "$FAKE_HOME/source/trunky" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
repo "$FAKE_HOME/elsewhere" main
ON_MAIN='Blocked: a commit on main'
export HOME="$FAKE_HOME"

blocks $HOOK 'git commit -m x'                      "$ON_MAIN" "$FAKE_HOME/source/x"
blocks $HOOK 'cd ~/source/x && git commit -m x'     "$ON_MAIN" "$TMP"
blocks $HOOK 'cd source/x && git commit -m x'       "$ON_MAIN" "$FAKE_HOME"
blocks $HOOK "cd \"$FAKE_HOME/source/x\" && git commit -m x" "$ON_MAIN" "$TMP"
blocks $HOOK '(cd ~/source/x && git commit -m x)'   "$ON_MAIN" "$TMP"
blocks $HOOK 'cd ~/source/x; git commit -m x'       "$ON_MAIN" "$TMP"
blocks $HOOK 'git commit -m x'                      'Blocked: a commit on trunk' "$FAKE_HOME/source/trunky"
passes $HOOK 'git status'                           "$FAKE_HOME/source/x"
passes $HOOK 'git commit -m x'                      "$FAKE_HOME/elsewhere"
passes $HOOK 'cd ~/elsewhere && git commit -m x'    "$FAKE_HOME/source/x"
git -C "$FAKE_HOME/source/x" switch -q -c feature
passes $HOOK 'git commit -m x'                      "$FAKE_HOME/source/x"
git -C "$FAKE_HOME/source/x" switch -q --detach
passes $HOOK 'git commit -m x'                      "$FAKE_HOME/source/x"
fails_open $HOOK 'not json'                         'unparsable payload'
fails_open $HOOK '{}'                               'no command'
fails_open $HOOK '{"tool_input": {"command": "git commit -m x"}}' 'no cwd and no cd'

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
