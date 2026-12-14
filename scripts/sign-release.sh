#!/bin/bash
# Only run on a disposable GitHub-hosted macOS runner.
set -euo pipefail
set +x
umask 077
for key in DEVELOPER_ID_P12_BASE64 DEVELOPER_ID_P12_PASSWORD APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID; do
  if [[ -z "${!key:-}" ]]; then
    echo "::error::Missing $key. Release blocked."
    exit 1
  fi
done
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || exit 1
[[ "${SIGNING_RUNNER:-}" == github-hosted && "${RUNNER_OS:-}" == macOS ]] || exit 1
app="$PWD/redisos.app"
helper="$app/Contents/MacOS/redisos-decode"
[[ -x "$helper" && -x "$app/Contents/MacOS/redisos" ]] || exit 1
work=$(mktemp -d "${RUNNER_TEMP:?}/redisos-sign.XXXXXX")
keychain="$work/signing.keychain-db"
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  rm -f "$work/identity.p12" "$work/app.zip" "$work/G2.cer"
}
trap cleanup EXIT
keypass=$(openssl rand -hex 32)
security create-keychain -p "$keypass" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$keypass" "$keychain"
security list-keychains -d user -s "$keychain"

# Install Apple's pinned Developer ID G2 intermediate without changing trust settings.
curl -fsS --retry 3 https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer -o "$work/G2.cer"
echo "f16cd3c54c7f83cea4bf1a3e6a0819c8aaa8e4a1528fd144715f350643d2df3a  $work/G2.cer" | shasum -a 256 -c -
security add-certificates -k "$keychain" "$work/G2.cer"
printf '%s' "$DEVELOPER_ID_P12_BASE64" | base64 -D > "$work/identity.p12"
unset DEVELOPER_ID_P12_BASE64
security import "$work/identity.p12" -k "$keychain" -P "$DEVELOPER_ID_P12_PASSWORD" -T /usr/bin/codesign
unset DEVELOPER_ID_P12_PASSWORD
rm -f "$work/identity.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keypass" "$keychain" >/dev/null
unset keypass
identity=$(security find-identity -v -p codesigning "$keychain" |
  awk -v team="($APPLE_TEAM_ID)" '/Developer ID Application:/ && index($0, team) {print $2}')
if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
  echo "::error::Expected one valid Developer ID Application identity for this team."
  exit 1
fi
xcrun notarytool store-credentials redisos --keychain "$keychain" --validate \
  --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID"
unset APPLE_ID APPLE_APP_SPECIFIC_PASSWORD

notarize() {
  local file="$1" report="$work/$2.json" id
  if ! xcrun notarytool submit "$file" --keychain "$keychain" --keychain-profile redisos \
      --wait --timeout 40m --output-format json > "$report" ||
      ! jq -e '.status == "Accepted"' "$report" >/dev/null; then
    id=$(jq -r '.id // empty' "$report" || true)
    echo "::error::Apple did not accept $file. Submission ID $id"
    if [[ -n "$id" ]]; then
      xcrun notarytool log "$id" --keychain "$keychain" --keychain-profile redisos || true
    fi
    return 1
  fi
  jq '{id,status}' "$report"
  xcrun stapler staple "$3"
  xcrun stapler validate "$3"
}

# Sign nested code first. Staple the app before building the outer image.
for target in "$helper" "$app"; do
  codesign --force --timestamp --options runtime --keychain "$keychain" --sign "$identity" "$target"
done
./scripts/verify-universal.sh "$app"
ditto -c -k --keepParent "$app" "$work/app.zip"
notarize "$work/app.zip" app "$app"
spctl --assess --type execute --verbose=2 "$app"
(umask 022; ./dmg.sh)
codesign --force --timestamp --keychain "$keychain" --sign "$identity" redisos.dmg
notarize redisos.dmg image redisos.dmg
codesign --verify --strict redisos.dmg
spctl --assess --type open --context context:primary-signature --verbose=2 redisos.dmg
