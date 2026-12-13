#!/bin/sh
set -eu
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modules"
app="$PWD/redisos.app"
version=$(./scripts/version.sh "v${APP_VERSION:-0.0.1}")
build=${APP_BUILD:-12}
case "$build" in ''|*[!0-9]*) echo "Invalid build number" >&2; exit 1;; esac
mkdir -p "$app/Contents/MacOS" "$CLANG_MODULE_CACHE_PATH"
mkdir -p "$app/Contents/Resources" .build/redisos.iconset
cp Resources/Credits.html "$app/Contents/Resources/Credits.html"
swift Tools/Icon.swift .build/redisos.iconset "$app/Contents/Resources/redisos.icns"
export GOCACHE="$PWD/.build/gocache"
for arch in arm64 x86_64; do
    out="$PWD/.build/universal/$arch"
    mkdir -p "$out"
    goarch=$arch
    if [ "$arch" = x86_64 ]; then goarch=amd64; fi
    echo "Building $arch"
    (cd Decoder && CGO_ENABLED=0 GOOS=darwin GOARCH="$goarch" GOAMD64=v1 GOARM64=v8.0 \
        go build -trimpath -ldflags="-s -w" -o "$out/redisos-decode" .)
    swiftc -O -target "$arch-apple-macosx14.0" Sources/redisos/*.swift -o "$out/redisos"
done
for exe in redisos redisos-decode; do
    xcrun lipo -create ".build/universal/arm64/$exe" ".build/universal/x86_64/$exe" \
        -output "$app/Contents/MacOS/$exe"
done
codesign --force --sign - "$app/Contents/MacOS/redisos-decode"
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
./scripts/verify-universal.sh "$app"
echo "$app"
