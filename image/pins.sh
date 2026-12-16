# SPDX-License-Identifier: BSD-2-Clause
#
# image/pins.sh -- what the image is built from, read by build.sh, and
# the test kernel and Debian testing image the arm64 check takes.
# shellcheck shell=sh disable=SC2034

SNAPSHOT=20261119T120000Z
LLVM=23
OPENSSL_VERSION=3.5.10
OPENSSL_SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
LIBTPMS_COMMIT=165c303ccc4784fb3d8cadbb3d71205641ba380b
LIBTPMS_SHA256=b5b4917ab5f9360377a93f74b406fbc2e5ee0a1a0b6d18018762793d03f48741
# The test kernel of testing/vm/kernel-artifact.sh, for its BTF alone.
KERNEL_RUN_ID=45212180772
KERNEL_SHA256=f3e660ce7b1e0cea8d3d1c19d8f3a75097c8aa9cf1dbc10b7ad81abfa2134a9b
# The arm64 check's container, as upstream's build.yml pins it.
DEBIAN_TESTING=mirror.gcr.io/library/debian:testing@sha256:c240b815979ec685c62bcab142767b8b4fef7599f333e648b5373aebff20e781
