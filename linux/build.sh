#!/bin/bash
# Usage: bash linux/build.sh [test|release]   Puts shared/ and linux/ together in out/linux and builds there.
# Needs Clang 19 (BLOOD_CC=clang-19), wgpu-native v29 in /usr/local, patchelf, and the packages named in .github/workflows/linux.yml.
set -eo pipefail; cd "$(dirname "$0")/.."; S=out/linux; mkdir -p "$S"; rm -f "${S:?}"/*.blood
cp shared/*.h shared/*.blood linux/*.blood linux/tools/try.blood tools/try_clean.blood linux/package.lock linux/linux.c "$S/"; cd "$S"
blood pkg fetch
blood check
if [ "$1" = test ]; then bash ../../linux/tools/test-camera-snapshot.sh; blood test; fi
[ "$1" = release ] || exit 0
D=dist/BloodTrail; mkdir -p "$D"
blood build bloodtrail.app.main --release -o "$D/BloodTrail"
blood build bloodtrail.cli.main --release -o dist/bt
blood build bloodtrail.trial.main --release -o dist/try
blood build bloodtrail.tryclean.main --release -o dist/tryclean
# The drawing library travels beside the program, so nobody has to install it.
mkdir -p "$D/fonts"; cp ../../linux/fonts/* "$D/fonts/"; mkdir -p "$D/licenses"; cp ../../LICENSE ../../licenses/* "$D/licenses/"
cp /usr/local/lib/libwgpu_native.so "$D/"; strip "$D/libwgpu_native.so"
patchelf --set-rpath '$ORIGIN' "$D/BloodTrail"; patchelf --set-rpath '$ORIGIN/BloodTrail' dist/bt dist/try dist/tryclean
tar -C dist -czf dist/BloodTrail-linux-x86_64.tar.gz BloodTrail
ls -l "$D" dist
