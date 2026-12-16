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
#   spdx | unused | shellcheck | coccinelle | sparse
#                   the lint checks of upstream's lint.yml; COCCI_SHARD
#                   names one slow Coccinelle rule, or rest1 or rest2
#   checkpatch      checkpatch over the pull request's commits
#   btf             the image's kernel BTF has what the BPF programs need
#   scan-build      clang's static analyzer over the build
#   commits         build each of the pull request's commits on its own
#
# With SEED=1 a job builds and stops, to fill the compiler cache.
# FUZZ_SECONDS (60) is how long the changed targets fuzz; the pull
# request's changed files are in /host/.git/ci-changed. The checkpatch
# and commits jobs take PR_BASE and PR_HEAD.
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

# What msan-tests.sh builds and runs with: the libraries the image built
# under MSan, found by the binaries' run path.
msan_env() {
	export CC=clang-23 PATH="$opt/msan/bin:$PATH"
	export PKG_CONFIG_PATH="$opt/msan/lib/pkgconfig"
	export LDFLAGS="-Wl,-rpath,$opt/msan/lib"
}

# Build every fuzz target and run none, for a seed.
build_fuzzers() {
	make -C testing kernel-btf
	make -C . config
	make -j"$jobs" -f Makefile.shirudo fuzz-targets "$@"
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
	# t0003 checks the tree with checkpatch.pl, which this fetches.
	sh .github/scripts/check-style.sh --types >/dev/null
	make tests VM=0 BACKEND=0 SANITIZE=address,undefined
	;;
msan)
	if [ "${SEED:-0}" = 1 ]; then
		msan_env
		make -j"$jobs" -C testing SANITIZE=memory build-unit
		build_fuzzers SANITIZE=memory FUZZ_CC=clang-23
		seed_done
	fi
	MSAN_PREFIX="$opt/msan" sh .github/scripts/msan-tests.sh 0
	# The fuzz targets' builds above wrote the lists changed_fuzzers
	# reads. LuaJIT's decoder target stays out, as msan-tests.sh says.
	fuzzers=$(changed_fuzzers | grep -vx decoder || :)
	if [ -n "$fuzzers" ]; then
		msan_env
		FUZZ_JOBS=$(echo "$fuzzers" | wc -l) \
			make -C testing fuzz SANITIZE=memory FUZZ_CC=clang-23 \
			FUZZ_SECONDS="$seconds" FUZZERS="$(echo "$fuzzers" | xargs)"
	fi
	;;
fuzz)
	use_openssl "$opt/libtpms"
	if [ "${SEED:-0}" = 1 ]; then
		build_fuzzers
		seed_done
	fi
	make -j"$jobs" -C testing fuzz FUZZ_SECONDS=0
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
spdx)
	sh .github/scripts/check-spdx.sh
	;;
unused)
	sh .github/scripts/check-unused.sh
	;;
shellcheck)
	# The scripts ludeeus/action-shellcheck finds: by extension or by a
	# shell's #! line, outside vendor/.
	git ls-files -- ':!:vendor/*' | while read -r f; do
		case $f in
		*.sh | *.bash) echo "$f" ;;
		*) [ -f "$f" ] && head -n1 "$f" |
			grep -qE '^#! */(usr/)?bin/(env +)?(ba|da|k)?sh( |$)' &&
			echo "$f" || : ;;
		esac
	done | xargs shellcheck --severity=error
	;;
coccinelle)
	# The rules take five minutes on four CPUs, a minute and a half of
	# it in each slow one, so a check runs one shard: a slow rule alone,
	# or every other one of the rest, rest1 from the first and rest2
	# from the second.
	slow='break_error dead_store'
	case ${COCCI_SHARD:-all} in
	all) set -- ;;
	rest1 | rest2)
		set --
		i=0
		[ "$COCCI_SHARD" = rest1 ] || i=1
		for r in testing/coccinelle/*.cocci; do
			r=$(basename "$r" .cocci)
			case " $slow " in *" $r "*) continue ;; esac
			[ $((i % 2)) -eq 1 ] || set -- "$@" "$r"
			i=$((i + 1))
		done
		;;
	*) set -- "$COCCI_SHARD" ;;
	esac
	sh .github/scripts/check-coccinelle.sh "$@"
	;;
sparse)
	use_openssl
	sh .github/scripts/check-sparse.sh
	;;
checkpatch)
	sh .github/scripts/check-style.sh "${PR_BASE:?}..${PR_HEAD:?}"
	;;
btf)
	# What upstream's bpf-next BTF job asserts of the kernel the BPF
	# programs build against, here the one the image holds.
	grep -aq signature_size "$opt/vmlinux.btf" || {
		echo "$opt/vmlinux.btf lacks bpf_attr.signature_size" >&2
		exit 1
	}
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
	sh .github/scripts/build-commits.sh "${PR_BASE:?}..${PR_HEAD:?}"
	ccache -s
	;;
*)
	echo "job.sh: unknown job $job" >&2
	exit 2
	;;
esac
