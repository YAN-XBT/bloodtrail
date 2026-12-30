#!/bin/bash
# Usage: bash linux/build.sh [test|release]   Puts shared/ and linux/ together in out/linux and builds there.
# `test` also works on a Windows or Mac PC, against a made-up Linux. `release` needs a Linux PC.
set -eo pipefail; cd "$(dirname "$0")/.."; S=out/linux; mkdir -p "$S"; rm -f "${S:?}"/*.blood
cp shared/*.blood linux/*.blood linux/package.lock linux/linux.c linux/tools/fake.c "$S/"; cd "$S"
blood pkg fetch
blood check
if [ "$1" = test ]; then blood test; fi
[ "$1" = release ] || exit 0
[ "$(uname)" = Linux ] || { echo "A Linux PC is needed for this step."; exit 1; }
mkdir -p dist
blood build bloodtrail.cli.main --release -o dist/bt
du -sh dist/bt
