#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# bin/job.sh -- one check, run as root in shirudo-ci's image with the
# stacked shirudo tree at /host, this repository at /ci and the compiler
# cache at /ccache:
#
#   asan            build with gcc under ASan and UBSan, run the host suite
#   msan            the unit tests under MSan, every fuzz target on its
#                   corpus, and the changed targets fuzzed
#   fuzz            every fuzz target under libFuzzer on its corpus, and
#                   the targets the pull request reaches fuzzed
#   gcc | clang     the release build, its helpers and the unit tests
#   lint            SPDX, unused functions, ShellCheck, Coccinelle, sparse,
#                   and checkpatch over the pull request's commits
#   scan-build      clang's static analyzer over the build
#   commits         build each of the pull request's commits on its own
#
# With SEED=1 a job builds and stops, to fill the compiler cache.
# FUZZ_SECONDS (60) is how long the changed targets fuzz; the pull
# request's changed files are in /host/.git/ci-changed. The commits job
# takes BASE_SHA and HEAD_SHA.
#
#   bin/job.sh <job>

set -eu

job=${1:?usage: job.sh <job>}
seconds=${FUZZ_SECONDS:-60}
opt=/opt/shirudo-ci
jobs=$(nproc)

cd /host
git config --global --add safe.directory '*'
export TEST_JOBS="$jobs"
export PATH="/usr/lib/ccache:$PATH"
export CCACHE_DIR=/ccache CCACHE_MAXSIZE=2G CCACHE_BASEDIR=/host
ccache -z >/dev/null
mkdir -p artifacts/bpf-next-kernel-debs
cp "$opt/vmlinux.btf" artifacts/bpf-next-kernel-debs/vmlinux.btf

# OpenSSL >= 3.5, which the distribution's predates; MSan links its own.
use_openssl() {
	export PATH="$opt/openssl/bin:$PATH"
	export PKG_CONFIG_PATH="$opt/openssl/lib/pkgconfig${1:+:$1/lib/pkgconfig}"
	export LD_LIBRARY_PATH="$opt/openssl/lib${1:+:$1/lib}"
}

# The fuzz targets the pull request reaches, one per line.
changed_fuzzers() {
	[ "${SEED:-0}" = 1 ] || sh /ci/bin/fuzz-changed.sh .git/ci-changed
}

seed_done() {
	ccache -s
	[ "${SEED:-0}" = 1 ] || return 0
	exit 0
}

case $job in
asan)
	use_openssl
	export CC=gcc SHIRUDO_SKIP_TREE_CHECKS=1
	# Each goal in parallel and one goal after another: two goals at
	# once would both write util/version_id.c.
	make -j"$jobs" SANITIZE=address,undefined all shirudo-build
	make -j"$jobs" -C testing SANITIZE=address,undefined build-unit
	make -j"$jobs" -C testing SANITIZE=address,undefined build-operator
	seed_done
	make tests VM=0 BACKEND=0 SANITIZE=address,undefined
	;;
msan)
	MSAN_PREFIX="$opt/msan" sh .github/scripts/msan-tests.sh 0
	seed_done
	# The fuzz targets' builds above wrote the lists changed_fuzzers
	# reads. LuaJIT's decoder target stays out, as msan-tests.sh says.
	fuzzers=$(changed_fuzzers | grep -vx decoder || :)
	if [ -n "$fuzzers" ]; then
		CC=clang-23 PATH="$opt/msan/bin:$PATH" \
			PKG_CONFIG_PATH="$opt/msan/lib/pkgconfig" \
			LDFLAGS="-Wl,-rpath,$opt/msan/lib" \
			FUZZ_JOBS=$(echo "$fuzzers" | wc -l) \
			make -C testing fuzz SANITIZE=memory FUZZ_CC=clang-23 \
			FUZZ_SECONDS="$seconds" FUZZERS="$(echo "$fuzzers" | xargs)"
	fi
	;;
fuzz)
	use_openssl "$opt/libtpms"
	make -j"$jobs" -C testing fuzz FUZZ_SECONDS=0
	seed_done
	fuzzers=$(changed_fuzzers)
	if [ -n "$fuzzers" ]; then
		# All at once, so the job keeps to its time however many a
		# change reaches.
		FUZZ_JOBS=$(echo "$fuzzers" | wc -l) \
			make -C testing fuzz FUZZ_SECONDS="$seconds" \
			FUZZERS="$(echo "$fuzzers" | xargs)"
	fi
	;;
gcc | clang)
	use_openssl
	make -j"$jobs" CC="$job"
	make CC="$job" shirudo-build
	make CC="$job" quote-check
	make -j"$jobs" -C testing CC="$job" test-helpers
	seed_done
	make -C testing CC="$job" unit
	sh .github/scripts/check-operator-linkage.sh shirudo \
		tools/shirudo-build/shirudo-build
	sh .github/scripts/check-static-target.sh \
		tools/quote-check/shirudo-quote-check
	;;
lint)
	use_openssl
	rc=0
	# check <name> <command>...: run every check, fail if any did.
	check() {
		name=$1
		shift
		printf '::group::%s\n' "$name"
		if "$@"; then
			printf '::endgroup::\n'
		else
			printf '::endgroup::\n::error::%s failed\n' "$name"
			rc=1
		fi
	}
	check SPDX sh .github/scripts/check-spdx.sh
	check 'Unused functions' sh .github/scripts/check-unused.sh
	check ShellCheck sh -c "git ls-files -z -- '*.sh' ':!:vendor/*' |
		xargs -0 shellcheck --severity=error"
	check Coccinelle sh .github/scripts/check-coccinelle.sh
	check Sparse sh .github/scripts/check-sparse.sh
	check Checkpatch sh .github/scripts/check-style.sh \
		"${BASE_SHA:?}..${HEAD_SHA:?}"
	exit "$rc"
	;;
scan-build)
	use_openssl
	export BPF_VMLINUX_BTF=$opt/vmlinux.btf
	scan-build-23 --status-bugs --use-cc=clang-23 --exclude vendor \
		-o build/scan-build \
		sh -c "make -j$jobs ANALYZE=1 && make ANALYZE=1 shirudo-build &&
			make ANALYZE=1 quote-check"
	;;
commits)
	use_openssl
	export GITHUB_ACTIONS=true
	sh .github/scripts/build-commits.sh "${BASE_SHA:?}..${HEAD_SHA:?}"
	ccache -s
	;;
*)
	echo "job.sh: unknown job $job" >&2
	exit 2
	;;
esac
