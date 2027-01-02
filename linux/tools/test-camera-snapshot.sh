#!/bin/bash
# Native regression for the Linux sampler; temporary proc/dev fixtures only.
set -euo pipefail
cd "$(dirname "$0")/../.."
d=$(mktemp -d)
trap 'rm -rf -- "$d"' EXIT
mkdir -p "$d/dev" "$d/proc/1234/fd"
touch "$d/dev/video0"
# Use the same compiler selected for Blood, or the system C compiler.
# Respect standard build flags for locally staged headers/libraries.
"${CC:-${BLOOD_CC:-cc}}" ${CPPFLAGS:-} ${CFLAGS:-} -std=c11 -O2 -I shared \
    linux/linux.c linux/tools/camera_snapshot_test.c \
    -Wl,--wrap=opendir,--wrap=fopen ${LDFLAGS:-} ${LIBS:--lxcb} -o "$d/test"
"$d/test" "$d"
