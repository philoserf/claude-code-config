#!/usr/bin/env bash
# Pushes one existing tag of one philoserf repo to its origin, from any
# directory. It exists so a permission rule can allow that and nothing else:
# `git -C * push …` would also allow `-c core.sshCommand=…`, which runs any
# command.
#
# Usage: push-tag.sh REPO TAG
#   REPO  a directory name under ~/source/philoserf, not a path
#   TAG   a tag that already exists there
#
# Exit 0: origin has the tag. Exit 1: nothing was pushed, or git's push failed.

set -uo pipefail

if [ "$#" -ne 2 ]; then
  echo "Usage: push-tag.sh REPO TAG" >&2
  exit 1
fi

# A leading letter or digit rules out options, `..` and a `+` force; no slash or
# colon rules out paths and a refspec with a destination.
NAME_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'
for arg in "$1" "$2"; do
  if ! [[ "$arg" =~ $NAME_RE ]]; then
    echo "Not pushing: '$arg' is not a bare repo or tag name." >&2
    exit 1
  fi
done

REPO="$HOME/source/philoserf/$1"
REF="refs/tags/$2"

# Without its own .git, git would walk up and act on an enclosing repo.
if [ ! -e "$REPO/.git" ]; then
  echo "Not pushing: $REPO is not a git repo." >&2
  exit 1
fi
if ! git -C "$REPO" show-ref --verify --quiet "$REF"; then
  echo "Not pushing: $1 has no tag $2." >&2
  exit 1
fi

git -C "$REPO" push origin "$REF" || exit 1
