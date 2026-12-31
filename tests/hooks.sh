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
echo "guard-rules-loaded.sh"
HOOK=guard-rules-loaded.sh
UNREAD='Blocked: this writes '
R0="$TMP/r0.jsonl"; printf '{"type":"mode"}\n' > "$R0"
load() { # file rule...: records each rule as Claude Code does when it loads one
  local f=$1; shift
  for r in "$@"; do printf '{"attachment":{"type":"nested_memory","path":"/u/.claude/rules/%s","content":{}}}\n' "$r" >> "$f"; done
}
R1="$TMP/r1.jsonl"; load "$R1" go.md how-we-build.md
R2="$TMP/r2.jsonl"; load "$R2" go.md how-we-build.md; printf '{"type":"system","subtype":"compact_boundary"}\n' >> "$R2"
R3="$TMP/r3.jsonl"; load "$R3" go.md
R4="$TMP/r4.jsonl"; load "$R4" how-we-build.md
printf '{"message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/u/.claude/rules/go.md"}}]}}\n' >> "$R4"
# Text that only quotes a record, as a tool result would, is not one.
R5="$TMP/r5.jsonl"; jq -nc --rawfile r "$R1" '{type: "user", content: $r}' > "$R5"

rules() { # expect(blocks|passes) transcript tool value [agent]
  local key=command; [ "$3" = Write ] && key=file_path
  run "$HOOK" "$(jq -n --arg t "$2" --arg n "$3" --arg k "$key" --arg v "$4" --arg a "${5:-}" \
    '{tool_name: $n, tool_input: {($k): $v}, transcript_path: $t} + (if $a == "" then {} else {agent_id: $a} end)')"
  if [ "$1" = blocks ]; then
    if [ "$CODE" = 2 ] && [ "${ERR#"$UNREAD"}" != "$ERR" ]; then ok "blocks unread: $3 $4"
    else bad "blocks unread: $3 $4" "exit $CODE, stderr: $ERR"; fi
  else
    if [ "$CODE" = 0 ]; then ok "passes: $3 $4 (${2##*/})"; else bad "passes: $3 $4 (${2##*/})" "exit $CODE: $ERR"; fi
  fi
}
rules blocks "$R0" Write /u/source/x/main.go
rules blocks "$R0" Write /u/source/x/a.ts
rules blocks "$R0" Write /u/source/x/a.py
rules passes "$R1" Write /u/source/x/main.go
rules blocks "$R1" Write /u/source/x/a.ts
rules blocks "$R2" Write /u/source/x/main.go
rules blocks "$R3" Write /u/source/x/main.go
rules passes "$R4" Write /u/source/x/main.go
rules blocks "$R5" Write /u/source/x/main.go
rules passes "$R0" Write /u/source/x/README.md
rules passes "$R0" Write /private/tmp/s/x.go
rules passes "$R0" Write /u/source/x/main.go some-agent
rules passes "$TMP/missing.jsonl" Write /u/source/x/main.go
# Three of these four shapes wrote Go in the farport session.
rules blocks "$R0" Bash $'cat > cmd/x/main.go <<\'E\'\npackage main\nE'
rules blocks "$R0" Bash "sed -i '' 's/a/b/' internal/file/read.go"
rules blocks "$R0" Bash $'cat > $S/a.js <<\'E\'\nawait Bun.write("internal/file/read.go", t)\nE\nbun $S/a.js'
rules blocks "$R0" Bash $'uv run - <<\'E\'\nopen("tool.py", "w").write(t)\nE'
rules blocks "$R0" Bash 'printf x | tee -a src/a.ts'
rules blocks "$R0" Bash 'echo x >> "$HOME/source/x/a.go"'
rules blocks "$R0" Bash 'cd ~/x && echo x>a.go; ls'
rules passes "$R1" Bash "sed -i '' 's/a/b/' internal/file/read.go"
rules passes "$R0" Bash "sed -n 1,20p internal/file/read.go"
rules passes "$R0" Bash "sed -i '' 's/a/b/' README.md && cat main.go"
rules passes "$R0" Bash 'go test ./... > out.txt; cat main.go'
rules passes "$R0" Bash 'cat > $S/check.ts <<E'
rules passes "$R0" Bash 'cat main.go > /tmp/copy.go'
rules passes "$R0" Bash 'grep -n "x > y.go" notes.md'
rules passes "$R0" Bash 'git commit -m "write main.go > other.go"'
rules passes "$R0" Bash 'golangci-lint run ./... --fix'
# From the replay of 80 sessions: scratch work reached by cd, and a name in prose.
rules passes "$R0" Bash $'cd /private/tmp/s/scratchpad\ncat > dump.py <<\'E\'\nE'
rules passes "$R0" Bash $'S=/private/tmp/s/scratchpad; cd "$S" && cat > dump.py <<\'E\'\nE'
rules passes "$R0" Bash $'uv run - <<\'E\'\nopen("j.md","w").write("the `needs.py` skill")\nE'
rules passes "$R0" Bash $'uv run - <<\'E\'\nfor p in d.glob("*.py"): open("a.md","w")\nE'
rules blocks "$R0" Bash $'S=/private/tmp/s; cd ~/source/x; cat > dump.py <<\'E\'\nE'
rules blocks "$R0" Bash $'cd /private/tmp/s; cat > /u/source/x/dump.py <<\'E\'\nE'
fails_open $HOOK 'not json' 'unparsable payload'
fails_open $HOOK '{"tool_name": "Write", "tool_input": {"file_path": "/u/a.go"}}' 'no transcript'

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

# Rule 3. The first is the command from 2026-12-22 that left a file unedited and
# made a negative test pass for the wrong reason.
SEDI="Blocked: \`-i\` comes after sed's expression"
blocks $HOOK "sed 's/2026-10-01/2026-10-02/' -i '' content/newsletter/autumn-2026.md" "$SEDI"
blocks $HOOK "cd x && sed -E 's/a/b/' -i '' f" "$SEDI"
blocks $HOOK "for f in a b; do sed 's/a/b/' \"\$f\" -i ''; done" "$SEDI"
passes $HOOK "sed -i '' 's/a/b/' f"
passes $HOOK "sed -E -i '' 's/a/b/' f"
passes $HOOK "sed -e 's/a/b/' -i '' f"
passes $HOOK "sed -n -e 's/a/b/p' -i '' f"
passes $HOOK "sed -i '' -e 's/a/b/' -e 's/c/d/' f"
passes $HOOK "sed 's/a/b/' f | grep -i x"
passes $HOOK "sed -n 1,5p f; grep -i x f"
passes $HOOK "echo \"sed 's/a/b/' -i '' f\""

# Rule 4. The first is the other command from 2026-12-22.
MOD='Blocked: zsh reads the `:`'
blocks $HOOK 'git show $c:content/_index.md' "$MOD"
blocks $HOOK 'git show "$c:content/_index.md"' "$MOD"
passes $HOOK 'git show "${c}:content/_index.md"'
# From the PR #472 review: a quote between the name and the word ends the name.
passes $HOOK 'git show "$c":content/x.md'
passes $HOOK 'git show "$c:"content/x.md'
passes $HOOK 'echo "$(git show "$c":content/x)"'
blocks $HOOK 'echo "$(git show $c:content/x)"' "$MOD"
passes $HOOK 'git show $c:README.md'
passes $HOOK 'echo $f:t $f:h/x $f:t:r $f:s/a/b/ $f:gs/a/b/'
passes $HOOK "echo '\$c:content'"
passes $HOOK 'echo "\$c:content" "$host:8080" "$name: a"'
passes $HOOK $'cat > x.sh <<\'EOF\'\ngit show $c:content/x\nEOF'

fails_open $HOOK 'not json'                         'unparsable payload'
fails_open $HOOK '{}'                               'no command'

echo
echo "guard-code-review.sh"
HOOK=guard-code-review.sh
NOPR='Blocked: this session'
mkdir "$TMP/bin"
cat > "$TMP/bin/gh" <<'GHEOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALLS"
case "$3" in
  7) echo '{"number":7}' ;;
  8) echo 'error connecting to api.github.com' >&2; exit 1 ;;
  9) echo 'failed to run git: fatal: not a git repository' >&2; exit 1 ;;
  *) echo "GraphQL: Could not resolve to a PullRequest with the number of $3. (repository.pullRequest)" >&2; exit 1 ;;
esac
GHEOF
chmod +x "$TMP/bin/gh"
review() { # expect(blocks|passes) args [skill]
  run "$HOOK" "$(jq -n --arg a "$2" --arg s "${3:-code-review}" --arg d "$TMP" \
    '{tool_name: "Skill", tool_input: {skill: $s, args: $a}, cwd: $d}')"
  if [ "$1" = blocks ] && [ "$CODE" = 2 ] && [ "${ERR#"$NOPR"}" != "$ERR" ]; then ok "blocks: $2"
  elif [ "$1" = passes ] && [ "$CODE" = 0 ]; then ok "passes: ${3:-} $2"
  else bad "$1: $2" "exit $CODE, stderr: $ERR"; fi
}
OLDPATH="$PATH"; export PATH="$TMP/bin:$PATH" GH_CALLS="$TMP/gh-calls"; : > "$GH_CALLS"
# The first is the call from 2026-12-22, made from a repo with no such PR.
review blocks 'medium 216'
review blocks '#216 --comment'
review blocks '--max-findings 7 216'
review blocks 'high 9'
review passes 'medium 7'
review passes 'medium 8'
: > "$GH_CALLS"
review passes 'medium https://github.com/o/r/pull/216 (see 3 files)'
review passes 'main...work'
review passes '--max-findings 216'
review passes ''
review passes '216' editor
if [ -s "$GH_CALLS" ]; then bad 'asks GitHub only about a bare number' "$(cat "$GH_CALLS")"; else ok 'asks GitHub only about a bare number'; fi
export PATH="$OLDPATH"
fails_open $HOOK 'not json'                         'unparsable payload'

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
