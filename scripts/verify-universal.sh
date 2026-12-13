#!/bin/sh
set -eu
app=${1:-redisos.app}
for exe in redisos redisos-decode; do
    file="$app/Contents/MacOS/$exe"
    xcrun lipo -info "$file"
    xcrun lipo "$file" -verify_arch arm64
    xcrun lipo "$file" -verify_arch x86_64
done
codesign --verify --all-architectures --deep --strict "$app"
