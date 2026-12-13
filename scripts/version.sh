#!/bin/sh
set -eu
tag=${1:?Expected a release tag}
case "$tag" in *[!a-z0-9.-]*) exit 1;; esac
if ! printf '%s\n' "$tag" | grep -Eq '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-(alpha|beta|rc)\.[1-9][0-9]*)?$'; then
    echo "Expected vX.Y.Z or vX.Y.Z-beta.N" >&2
    exit 1
fi
version=${tag#v}
printf '%s\n' "${version%%-*}"
