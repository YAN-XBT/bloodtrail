#!/bin/bash
# Usage: bash macos/widgets/build.sh [test|install|release]   `release` makes one app for both kinds of Mac and packs it.
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=15.0
out=../../out/widgets
mkdir -p "$out"
archs=("$(uname -m)"); [[ ${1:-} == release ]] && archs=(arm64 x86_64)
compile() { # compile OUT FLAGS... : one program, for every kind of Mac asked for
    local to=$1 parts=() a; shift
    for a in "${archs[@]}"; do
        clang -arch "$a" -fobjc-arc -I../../shared -c ../mac.m -o "$out/mac-$a.o"
        swiftc -target "$a-apple-macosx15.0" -O -Xlinker -dead_strip -import-objc-header Bridge.h Metrics.swift "$out/mac-$a.o" -framework CoreAudio -framework AppKit -framework QuartzCore "$@" -o "$out/part-$a"
        parts+=("$out/part-$a")
    done
    lipo -create "${parts[@]}" -output "$to"
}
if [[ ${1:-} == test ]]; then
    compile "$out/tests" Face.swift Tests.swift
    exec "$out/tests"
fi
app="$out/Blood Trail Widgets.app"
ext="$app/Contents/PlugIns/Gauges.appex"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$ext/Contents/MacOS"
plist() {
    cat > "$1/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Blood Trail Widgets</string>
<key>CFBundleIdentifier</key><string>io.github.bloodtrail.widgets$2</string>
<key>CFBundleExecutable</key><string>$3</string>
<key>CFBundlePackageType</key><string>$4</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.3</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
$5
</dict></plist>
EOF
}
plist "$app" "" Desktop APPL '<key>LSUIElement</key><true/><key>CFBundleIconFile</key><string>BloodTrail</string>'
plist "$ext" .gauges Gauges 'XPC!' '<key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>'
icons="$out/BloodTrail.iconset"; mkdir -p "$icons"
for s in 16 32 128 256 512; do
    sips -z $s $s ../../assets/icon-1024.png --out "$icons/icon_${s}x$s.png" >/dev/null
    sips -z $((s*2)) $((s*2)) ../../assets/icon-1024.png --out "$icons/icon_${s}x$s@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/BloodTrail.icns"
compile "$app/Contents/MacOS/Desktop" Face.swift Desktop.swift
compile "$ext/Contents/MacOS/Gauges" -D GALLERY -application-extension Face.swift Gallery.swift
codesign -fs "${SIGN_ID:--}" --entitlements Gallery.entitlements "$ext"
codesign -fs "${SIGN_ID:--}" "$app"
codesign --verify --deep --strict "$app"
if [[ ${1:-} == release ]]; then lipo -info "$app/Contents/MacOS/Desktop" "$ext/Contents/MacOS/Gauges"; ditto -c -k --keepParent "$app" "$out/BloodTrail-widgets-mac.zip"; fi
if [[ ${1:-} == install ]]; then
    mkdir -p ~/Applications
    ditto "$app" "$HOME/Applications/Blood Trail Widgets.app"
    open "$HOME/Applications/Blood Trail Widgets.app"
fi
