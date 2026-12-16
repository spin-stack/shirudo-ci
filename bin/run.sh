#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# bin/run.sh -- run bin/job.sh <job> in shirudo-ci's image on a runner,
# with the stacked shirudo tree <src> at /host. The image is the one
# image.digest names, or SHIRUDO_CI_IMAGE, one built here. The compiler
# cache starts from the seed the seed workflow published for <job>, when
# there is one, and is left in <ccache>.
#
#   bin/run.sh <src> <ccache> <job>

set -eu

src=$(realpath "${1:?usage: run.sh <src> <ccache> <job>}")
ccache=${2:?usage: run.sh <src> <ccache> <job>}
job=${3:?usage: run.sh <src> <ccache> <job>}
ci=$(cd "$(dirname "$0")/.." && pwd)
image=${SHIRUDO_CI_IMAGE:-ghcr.io/spin-stack/shirudo-ci/image@$(cat "$ci/image.digest")}
seeds=https://github.com/spin-stack/shirudo-ci/releases/download/ccache

# The compiler cache seed a job starts from: commits builds as gcc does,
# and the lint jobs compile nothing worth one.
case $job in
asan | msan | fuzz | gcc | clang) seed=$job ;;
commits) seed=gcc ;;
*) seed= ;;
esac

# MemorySanitizer's runtime refuses the 32 bits of mmap randomness of
# GitHub's Ubuntu runners; 28 is the kernel's default.
bits=$(sudo -n sysctl -n vm.mmap_rnd_bits 2>/dev/null || echo 28)
[ "$bits" -le 28 ] || sudo -n sysctl -qw vm.mmap_rnd_bits=28

mkdir -p "$ccache"
{ docker image inspect "$image" >/dev/null 2>&1 ||
	docker pull -q "$image" >/dev/null; } &
pull=$!
if [ -n "$seed" ] && [ "${SEED:-0}" != 1 ] && [ -z "$(ls -A "$ccache")" ]; then
	curl -fsSL --retry 3 "$seeds/$seed.tar.zst" |
		zstd -dcq | tar -C "$ccache" -x ||
		echo "run.sh: no compiler cache seed for $seed; building cold" >&2
fi
wait "$pull"

docker run --rm --privileged \
	-v "$src:/host" -v "$ci:/ci:ro" -v "$(realpath "$ccache"):/ccache" \
	-e FUZZ_SECONDS -e SEED -e PR_BASE -e PR_HEAD -e COCCI_SHARD \
	"$image" sh /ci/bin/job.sh "$job"
