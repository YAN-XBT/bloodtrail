#!/bin/bash
# Usage: bash macos/build.sh [test|release]   Puts shared/ and macos/ together in out/macos and builds there.
# `test` also works on a Windows PC, against a made-up Mac. `release` needs a Mac with Apple silicon; the result also runs on Intel.
set -eo pipefail; cd "$(dirname "$0")/.."; S=out/macos; mkdir -p "$S"; rm -f "${S:?}"/*.blood
cp shared/*.h shared/*.blood macos/*.blood macos/package.lock macos/mac.m macos/tools/fake.c tools/try_clean.blood "$S/"; cd "$S"
blood pkg fetch
blood check
if [ "$1" = test ]; then blood test; fi
[ "$1" = release ] || exit 0
[ "$(uname)" = Darwin ] || { echo "A Mac is needed for this step."; exit 1; }
A=dist/BloodTrail.app; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
# One file for both kinds of Mac.
both() { # both ENTRY OUT NAME: Apple silicon must work; without the Intel half the file is for Apple silicon only.
  blood build "$1" --release --target aarch64-apple-darwin -o "dist/arm64-$3"
  if blood build "$1" --release --target x86_64-apple-darwin -o "dist/x64-$3"; then lipo -create "dist/arm64-$3" "dist/x64-$3" -output "$2"
  else echo "NO INTEL BUILD of $3"; cp "dist/arm64-$3" "$2"; fi
  lipo -info "$2"
}
both bloodtrail.app.main "$A/Contents/MacOS/BloodTrail" app
both bloodtrail.cli.main dist/bt bt
both bloodtrail.tryclean.main dist/tryclean tryclean
codesign --force --sign - dist/bt dist/tryclean
I=dist/BloodTrail.iconset; mkdir -p "$I"
for s in 16 32 128 256 512; do
  sips -z $s $s ../../assets/icon-1024.png --out "$I/icon_${s}x$s.png" >/dev/null
  sips -z $((s*2)) $((s*2)) ../../assets/icon-1024.png --out "$I/icon_${s}x$s@2x.png" >/dev/null
done
iconutil -c icns "$I" -o "$A/Contents/Resources/BloodTrail.icns"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.bloodtrail</string>
  <key>CFBundleName</key><string>BLOOD TRAIL</string>
  <key>CFBundleExecutable</key><string>BloodTrail</string>
  <key>CFBundleIconFile</key><string>BloodTrail</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.3</string>
  <key>CFBundleVersion</key><string>0.1.3</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$A"; codesign --verify --strict "$A"
ditto -c -k --keepParent "$A" dist/BloodTrail-mac.zip
du -sh "$A" dist/BloodTrail-mac.zip
