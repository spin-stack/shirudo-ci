#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# bin/checkout.sh -- check out, in <dir>, what a pull request into
# spin-stack/shirudo's spinbox ships as: <sha>, its merge commit. spinbox
# is the only branch that takes one. The patch/* branches it was once
# stacked from are retired, so a pull request into one of them fails here
# rather than land where nothing reads it.
#
# Writes the files the pull request changes, one per line, to
# <dir>/.git/ci-changed.
#
#   bin/checkout.sh <dir> <base branch> <sha>

set -eu

dir=${1:?usage: checkout.sh <dir> <base branch> <sha>}
base=${2:?usage: checkout.sh <dir> <base branch> <sha>}
sha=${3:?usage: checkout.sh <dir> <base branch> <sha>}
repo=${SHIRUDO_REPO:-https://github.com/spin-stack/shirudo.git}

[ "$base" = spinbox ] || {
	echo "::error::$base takes no pull requests: open this one against spinbox" >&2
	exit 1
}

git init -q "$dir"
cd "$dir"
git config advice.detachedHead false
git fetch -q --no-tags "$repo" \
	+refs/heads/spinbox:refs/remotes/origin/spinbox \
	+refs/heads/main:refs/remotes/origin/main "$sha"
git checkout -q "$sha"
git diff --name-only origin/spinbox..."$sha" >.git/ci-changed
