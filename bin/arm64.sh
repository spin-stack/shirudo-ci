#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# bin/arm64.sh -- the arm64 check, on an arm64 runner: the stacked tree
# <src> built and its unit tests run on Debian testing, as upstream's
# build.yml does, against the BTF of the test kernel image/pins.sh names.
#
#   bin/arm64.sh <src>

set -eu

src=$(realpath "${1:?usage: arm64.sh <src>}")
ci=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=image/pins.sh
. "$ci/image/pins.sh"
work=$(mktemp -d)

curl -fsSL --retry 3 -o "$work/kernel.zip" \
	"https://github.com/shirudo-dev/shirudo/releases/download/test-kernel-$KERNEL_RUN_ID/kernel-packages-x86-64-ci.zip"
printf '%s  %s\n' "$KERNEL_SHA256" "$work/kernel.zip" | sha256sum -c --quiet
unzip -q -d "$work/kernel" "$work/kernel.zip" '*/vmlinux-*.btf'
mkdir -p "$src/build"
cp "$work"/kernel/*/vmlinux-*.btf "$src/build/vmlinux.btf"

docker run --rm -v "$src:/src" -w /src "$DEBIAN_TESTING" \
	sh .github/scripts/build-debian.sh build/vmlinux.btf
