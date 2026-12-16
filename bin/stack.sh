#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# bin/stack.sh -- check out, in <dir>, what a pull request into
# spin-stack/shirudo ships as: spinbox rebuilt the way shirudo's
# .github/spin/stack.sh builds it, origin/main with each patch branch
# merged in turn, but with <sha> in place of the pull request's base.
# <sha> is the pull request's merge commit, so the branch it stands for is
# the base as it will be once the pull request lands.
#
# A pull request into spinbox tests its own head: <sha> is that head.
#
# The patch branches and their order come from stack.sh on patch/fork, or
# on <sha> for a pull request into patch/fork. A merge that conflicts
# takes the resolution spinbox recorded for it: every merge on spinbox is
# replayed first, so rerere knows them. A conflict spinbox has no
# resolution for fails the stack; the base without the pull request is
# then tried, to say whose conflict it is.
#
# Writes the files the pull request changes, one per line, to
# <dir>/.git/ci-changed.
#
#   bin/stack.sh <dir> <base branch> <sha>

set -eu

dir=${1:?usage: stack.sh <dir> <base branch> <sha>}
base=${2:?usage: stack.sh <dir> <base branch> <sha>}
sha=${3:?usage: stack.sh <dir> <base branch> <sha>}
repo=${SHIRUDO_REPO:-https://github.com/spin-stack/shirudo.git}

die() {
	printf '::error::%s\n' "$*" >&2
	exit 1
}

git init -q "$dir"
cd "$dir"
git config user.name shirudo-ci
git config user.email shirudo-ci@users.noreply.github.com
git config advice.detachedHead false
git config rerere.enabled true
git config rerere.autoUpdate true
git fetch -q --no-tags "$repo" \
	+refs/heads/main:refs/remotes/origin/main \
	'+refs/heads/patch/*:refs/remotes/origin/patch/*' \
	+refs/heads/spinbox:refs/remotes/origin/spinbox \
	"$sha"

if [ "$base" = spinbox ]; then
	git checkout -q "$sha"
	git diff --name-only origin/spinbox..."$sha" >.git/ci-changed
	exit 0
fi

area=${base#patch/}
[ "$area" != "$base" ] || die "$base is neither spinbox nor a patch/* branch"
git diff --name-only "$sha^1" "$sha" >.git/ci-changed

if [ "$area" = fork ]; then
	script=$sha
else
	script=origin/patch/fork
fi
patches=$(git show "$script:.github/spin/stack.sh" |
	sed -n 's/^patches="\(.*\)"$/\1/p')
[ -n "$patches" ] || die "no patches=\"...\" line in $script:.github/spin/stack.sh"
case " $patches " in
*" $area "*) ;;
*) die "$base is not in the stack ($patches); add it to .github/spin/stack.sh on patch/fork" ;;
esac

# rerere learns each resolution spinbox's own merges recorded.
for m in $(git rev-list --merges --first-parent origin/main..origin/spinbox); do
	git checkout -q --detach "$m^1"
	if ! git merge -q --no-ff --no-edit "$m^2" >/dev/null 2>&1; then
		git rerere >/dev/null 2>&1
		git checkout -q "$m" -- .
		git rerere >/dev/null 2>&1
	fi
	git reset -q --hard
done

# stack <ref of the area under test>: build the stack in the work tree;
# fails naming the branch and the files of the first conflict rerere does
# not resolve.
stack() {
	git checkout -q --detach origin/main
	for p in $patches; do
		ref=origin/patch/$p
		[ "$p" != "$area" ] || ref=$1
		if git merge -q --no-ff --no-edit -m "spinbox: stack patch/$p" "$ref" \
			>/dev/null 2>&1; then
			continue
		fi
		unresolved=$(git diff --name-only --diff-filter=U)
		if [ -z "$unresolved" ] && git rev-parse -q --verify MERGE_HEAD >/dev/null; then
			git commit -q --no-edit
			echo "stack: patch/$p merged with spinbox's resolution" >&2
			continue
		fi
		echo "patch/$p: $(echo "$unresolved" | xargs)"
		git merge --abort 2>/dev/null || git reset -q --hard
		return 1
	done
}

if ! conflict=$(stack "$sha"); then
	if stack "origin/$base" >/dev/null; then
		die "this pull request does not stack: merging $conflict conflicts, and spinbox records no resolution for it. Rebase onto the branch it conflicts with, or rebuild spinbox with the resolution."
	fi
	die "the stack does not build even without this pull request: merging $conflict conflicts, and spinbox records no resolution for it. Rebuild spinbox with .github/spin/stack.sh to record one, then rerun this check."
fi
git log --oneline --first-parent origin/main..HEAD
