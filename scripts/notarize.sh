#!/bin/bash
set -euo pipefail
umask 077

for name in RELEASE_TAG RUNNER_TEMP DEVELOPER_ID_P12 DEVELOPER_ID_P12_PASSWORD APPLE_TEAM_ID APPLE_ID APPLE_PASSWORD; do
  if [[ -z ${!name:-} ]]; then
    echo "::error::Missing $name. Check the release environment secrets." >&2
    exit 1
  fi
done
cd "$(dirname "$0")/../.build/distribution"
app=MacManager.app
[[ "v$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$RELEASE_TAG" ]]
work=$(mktemp -d "$RUNNER_TEMP/macmanager.XXXXXXXX")
keychain="$work/signing.keychain-db"
# codesign resolves signing identities and certificate chains via the search list.
previous=()
while IFS= read -r path; do
  [[ -z "$path" ]] || previous+=("$path")
done < <(security list-keychains -d user | sed -E 's/^[[:space:]]*"//;s/"$//')
cleanup() {
  if (( ${#previous[@]} )); then
    security list-keychains -d user -s "${previous[@]}" || true
  fi
  security delete-keychain "$keychain" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT
password=$(openssl rand -hex 32)
printf '%s' "$DEVELOPER_ID_P12" | base64 -D > "$work/cert.p12"
unset DEVELOPER_ID_P12
security create-keychain -p "$password" "$keychain"
if (( ${#previous[@]} )); then
  security list-keychains -d user -s "$keychain" "${previous[@]}"
else
  security list-keychains -d user -s "$keychain"
fi
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/cert.p12" -k "$keychain" -P "$DEVELOPER_ID_P12_PASSWORD" -T /usr/bin/codesign
unset DEVELOPER_ID_P12_PASSWORD
rm "$work/cert.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
identity=$(security find-identity -v -p codesigning "$keychain" |
  awk -v team="($APPLE_TEAM_ID)" '/"Developer ID Application: / && index($0,team) {print $2}')
if [[ ! $identity =~ ^[A-F0-9a-f]{40}$ ]]; then
  echo "::error::Expected one valid Developer ID Application identity for the configured team." >&2
  exit 1
fi
security find-identity -v -p codesigning | grep -F "$identity" >/dev/null || {
  echo "::error::The imported signing identity is missing from the user keychain search list." >&2
  exit 1
}
framework="$app/Contents/Frameworks/Sparkle.framework"
helpers="$framework/Versions/B"
for part in "$helpers"/XPCServices/*.xpc "$helpers/Autoupdate" "$helpers/Updater.app" "$framework" "$app"; do
  codesign --force --options runtime --timestamp --sign "$identity" "$part"
done
codesign --verify --deep --strict --all-architectures "$app"
ditto -c -k --keepParent "$app" "$work/submission.zip"
auth=(--apple-id "$APPLE_ID" --password "$APPLE_PASSWORD" --team-id "$APPLE_TEAM_ID")
unset APPLE_PASSWORD
xcrun notarytool submit "$work/submission.zip" "${auth[@]}" --wait --timeout 40m \
  --output-format json > "$work/result.json"
status=$(plutil -extract status raw "$work/result.json")
submission=$(plutil -extract id raw "$work/result.json")
echo "Apple notarization $submission returned $status"
if [[ "$status" != Accepted ]]; then
  xcrun notarytool log "$submission" "${auth[@]}" || true
  exit 1
fi

xcrun stapler staple "$app"
archive="MacManager-$RELEASE_TAG-macOS-universal.zip"
ditto -c -k --keepParent "$app" "$archive"
ditto -x -k "$archive" "$work/unpacked"
final="$work/unpacked/$app"
codesign --verify --deep --strict --all-architectures "$final"
xcrun stapler validate "$final"
spctl --assess --type execute --verbose=2 "$final"
shasum -a 256 "$archive" > "$archive.sha256"
