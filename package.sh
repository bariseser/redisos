#!/bin/sh
set -eu
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modules"
app="$PWD/redisos.app"
version=$(./scripts/version.sh "v${APP_VERSION:-0.9.0}")
build=${APP_BUILD:-11}
case "$build" in ''|*[!0-9]*) echo "Invalid build number" >&2; exit 1;; esac
mkdir -p "$app/Contents/MacOS" "$CLANG_MODULE_CACHE_PATH"
mkdir -p "$app/Contents/Resources" .build/redisos.iconset
cp Resources/Credits.html "$app/Contents/Resources/Credits.html"
swift Tools/Icon.swift .build/redisos.iconset "$app/Contents/Resources/redisos.icns"
export GOCACHE="$PWD/.build/gocache"
(cd Decoder && go build -trimpath -ldflags="-s -w" -o "$app/Contents/MacOS/redisos-decode" .)
codesign --force --sign - "$app/Contents/MacOS/redisos-decode"
swiftc -O -target "$(uname -m)-apple-macosx14.0" Sources/redisos/*.swift -o "$app/Contents/MacOS/redisos"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleIdentifier</key><string>local.redora.mac</string>
<key>CFBundleDisplayName</key><string>redisos</string>
<key>CFBundleName</key><string>redisos</string>
<key>CFBundleIconFile</key><string>redisos.icns</string>
<key>CFBundleExecutable</key><string>redisos</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
