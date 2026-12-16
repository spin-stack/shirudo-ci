#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
#
# bin/fuzz-changed.sh -- name the fuzz targets a change reaches: those
# whose sources, the files the target's fuzz-<target>.d lists, or seed
# corpus it touches, and every target when it touches what all of them
# build or run with. <changed> lists the changed files, one per line. Run
# after the targets are built, from the top of the shirudo checkout.
#
#   bin/fuzz-changed.sh <changed>

set -eu

changed=$(cat "${1:?usage: fuzz-changed.sh <changed>}")

targets() {
	for c in testing/fuzz/fuzz-*.c; do
		t=${c##*/fuzz-}
		echo "${t%.c}"
	done
}

for f in $changed; do
	case $f in
	Makefile.shirudo | testing/Makefile | testing/fuzz/run.sh | vendor/libbpf/*)
		targets
		exit 0
		;;
	esac
done

for t in $(targets); do
	d=testing/fuzz/fuzz-$t.d
	# A target with no list was not built: take it as reached.
	if [ ! -s "$d" ]; then
		echo "$t"
		continue
	fi
	deps=$(sed 's/^[^:]*://; s/\\$//' "$d" | xargs realpath -m --relative-to=.)
	for f in $changed; do
		case $f in
		testing/fuzz/corpus/"$t"/*)
			echo "$t"
			continue 2
			;;
		esac
		for dep in $deps; do
			if [ "$dep" = "$f" ]; then
				echo "$t"
				continue 3
			fi
		done
	done
done
