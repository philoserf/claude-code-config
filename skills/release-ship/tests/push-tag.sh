#!/usr/bin/env bash
# Fixture tests for push-tag.sh. A permission rule allows it with any arguments,
# so its refusals are the point: each is an argument that would push something
# other than one existing tag. HOME points at a throwaway tree with a bare origin.
#
# Usage: tests/push-tag.sh

set -uo pipefail

PUSHER="$(cd "$(dirname "$0")/.." && pwd)/scripts/push-tag.sh"
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s\n         %s\n' "$1" "$2"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want '$3', got '$2'"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/push-tag.XXXXXX")"
trap 'cd /; rm -rf "$WORK"' EXIT

# The fixture HOME also keeps the real global git config out.
export HOME="$WORK/home" XDG_CONFIG_HOME="$WORK/home/.config"
export GIT_CONFIG_COUNT=2 \
  GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=Test \
  GIT_CONFIG_KEY_1=user.email GIT_CONFIG_VALUE_1=t@example.com

ORIGIN="$WORK/origin"
REPO="$HOME/source/philoserf/fx"
mkdir -p "$REPO" "$HOME/source/philoserf/plain"
git init -q --bare "$ORIGIN"
git -C "$REPO" init -q -b main
git -C "$REPO" remote add origin "$ORIGIN"
git -C "$REPO" commit -q --allow-empty -m init
git -C "$REPO" tag -a 1.0.0 -m one
git -C "$REPO" tag -a 1.1.0 -m two
git -C "$REPO" branch branch-only

refs() { git -C "$ORIGIN" for-each-ref --format='%(refname)' | tr '\n' ' '; }
refuses() { # label args...
  local label="$1"; shift
  (cd / && "$PUSHER" "$@") >/dev/null 2>&1
  check "$label: exits 1" "$?" "1"
  check "$label: pushes nothing" "$(refs)" ""
}

echo "push-tag: refusals"

refuses "no arguments"
refuses "no tag" fx
refuses "a third argument" fx 1.0.0 --force
refuses "a path as the repo" ../philoserf/fx 1.0.0
refuses "an absolute path as the repo" "$REPO" 1.0.0
refuses "a dot-dot repo" .. 1.0.0
refuses "an option as the repo" -c 1.0.0
refuses "a repo that does not exist" nope 1.0.0
refuses "a directory that is not a repo" plain 1.0.0
refuses "an option as the tag" fx --all
refuses "a forced tag" fx +1.0.0
refuses "a refspec with a destination" fx 1.0.0:refs/heads/main
refuses "a glob" fx '*'
refuses "two refs in one argument" fx '1.0.0 main'
refuses "a tag that does not exist" fx 9.9.9
refuses "a branch name" fx branch-only

echo
echo "push-tag: the push"

(cd / && "$PUSHER" fx 1.0.0) >/dev/null 2>&1
check "an existing tag: exits 0" "$?" "0"
check "an existing tag: origin has that tag and nothing else" "$(refs)" "refs/tags/1.0.0 "

# A tag already on origin at another commit stays put: nothing here forces.
WAS="$(git -C "$ORIGIN" rev-parse refs/tags/1.0.0)"
git -C "$REPO" tag -d 1.0.0 >/dev/null
git -C "$REPO" tag -a 1.0.0 -m moved
(cd / && "$PUSHER" fx 1.0.0) >/dev/null 2>&1
check "a moved tag: exits 1" "$?" "1"
check "a moved tag: origin keeps the old one" "$(git -C "$ORIGIN" rev-parse refs/tags/1.0.0)" "$WAS"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
