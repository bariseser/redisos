#!/bin/sh
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d "$PWD/.build/dmg.XXXXXX")
ditto redisos.app "$stage/redisos.app"
./scripts/verify-universal.sh "$stage/redisos.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -volname redisos -srcfolder "$stage" -format UDZO redisos.dmg
# On macOS runners the new image may still be locked immediately after creation.
for delay in 1 2 4 8 16; do
    if result=$(LC_ALL=C hdiutil verify redisos.dmg 2>&1); then
        printf '%s\n' "$result"
        exit 0
    fi
    printf '%s\n' "$result" >&2
    case "$result" in
        *"Resource temporarily unavailable"*|*"Resource busy"*) sleep "$delay" ;;
        *) exit 1 ;;
    esac
done
hdiutil verify redisos.dmg
