#!/bin/sh
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d "$PWD/.build/dmg.XXXXXX")
ditto redisos.app "$stage/redisos.app"
./scripts/verify-universal.sh "$stage/redisos.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -volname redisos -srcfolder "$stage" -format UDZO redisos.dmg
hdiutil verify redisos.dmg
