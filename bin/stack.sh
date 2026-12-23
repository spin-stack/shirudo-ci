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
# spinbox is generated and takes no pull request, so one fails here. The
# base spinbox is for seed.yml, which builds the published spinbox itself.
# Whatever the base, a spinbox that holds a commit no patch branch has fails:
# the next rebuild would lose it.
#
# The patch branches and their order come from stack.sh on patch/fork, or
# on <sha> for a pull request into patch/fork. A merge that conflicts
# takes the resolution spinbox recorded for it: every merge on spinbox is
# replayed first, so rerere knows them. The merge of the pull request
# itself then takes the files still in conflict from resolve/<head
# branch>, when that branch's tip merges exactly the trees this merge
# does: the stack below it and <sha>. Nothing else of it is used, and the
# checks build and test the result, so a wrong resolution fails them.
# A conflict neither resolves fails the stack and is left in <dir>, to
# resolve by hand; the base without the pull request is tried first, to
# say whose conflict it is.
#
# Writes the files the pull request changes, one per line, to
# <dir>/.git/ci-changed.
#
#   bin/stack.sh <dir> <base branch> <sha> [<head branch>]

set -eu

dir=${1:?usage: stack.sh <dir> <base branch> <sha>}
base=${2:?usage: stack.sh <dir> <base branch> <sha>}
sha=${3:?usage: stack.sh <dir> <base branch> <sha>}
head=${4:-}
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
[ -z "$head" ] ||
	git fetch -q --no-tags "$repo" "+refs/heads/resolve/$head:refs/ci/resolve" \
		2>/dev/null || true

rule="spinbox is generated from main and the patch/* branches and holds no commit of its own: open a pull request against the change's patch/<area> branch, then run .github/spin/sync.sh regenerate (shirudo's AGENTS.md)"
if [ "$base" = spinbox ] && [ "$(git rev-parse "$sha")" != "$(git rev-parse origin/spinbox)" ]; then
	die "spinbox takes no pull requests. $rule"
fi
stray=$(git log --no-merges --format='%h %s' origin/main..origin/spinbox \
	--not --remotes='origin/patch/*')
[ -z "$stray" ] || die "the published spinbox holds commits that no patch/* branch has: $(echo "$stray" | paste -sd';'). $rule"

if [ "$base" = spinbox ]; then
	git checkout -q "$sha"
	: >.git/ci-changed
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

# resolve <ref> <files>: in the merge of <ref> under way, take <files>
# from resolve/<head branch>, if its tip merges the same two trees.
resolve() {
	r=refs/ci/resolve
	git rev-parse -q --verify "$r^2" >/dev/null || return 1
	if [ "$(git rev-parse "$r^1^{tree}")" != "$(git rev-parse "HEAD^{tree}")" ]; then
		echo "::error::resolve/$head is not built on the stack below patch/$area as it stands; build it again (shirudo-ci's README)" >&2
		return 1
	fi
	if [ "$(git rev-parse "$r^2^{tree}")" != "$(git rev-parse "$1^{tree}")" ]; then
		echo "::error::resolve/$head does not merge this pull request as it stands on $base; build it again (shirudo-ci's README)" >&2
		return 1
	fi
	echo "$2" | git --literal-pathspecs checkout -q "$r" --pathspec-from-file=- &&
		git commit -q --no-edit >&2
}

# stack <ref of the area under test>: build the stack in the work tree;
# fails naming the branch and the files of the first conflict nothing
# resolves, and leaves that merge in the work tree.
stack() {
	git reset -q --hard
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
		if [ "$ref" = "$sha" ] && resolve "$ref" "$unresolved"; then
			echo "stack: patch/$p merged with resolve/$head for $(echo "$unresolved" | xargs)" >&2
			continue
		fi
		echo "patch/$p: $(echo "$unresolved" | xargs)"
		return 1
	done
}

if ! conflict=$(stack "$sha"); then
	if stack "origin/$base" >/dev/null 2>&1; then
		stack "$sha" >/dev/null 2>&1 || true
		die "this pull request does not stack: merging $conflict conflicts, and neither spinbox nor resolve/${head:-<head branch>} resolves it. Rebase onto the branch it conflicts with, or push a resolution (shirudo-ci's README)."
	fi
	die "the stack does not build even without this pull request: merging $conflict conflicts, and spinbox records no resolution for it. Rebuild spinbox with .github/spin/stack.sh to record one, then rerun this check."
fi
git log --oneline --first-parent origin/main..HEAD
