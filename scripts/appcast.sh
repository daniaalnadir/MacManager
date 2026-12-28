#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$RELEASE_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
tool=.build/artifacts/sparkle/Sparkle/bin/sign_update
dir=.build/distribution
name="MacManager-$RELEASE_TAG-macOS-universal.zip"
zip="$dir/$name"
version="${RELEASE_TAG#v}"
[[ "$(plutil -extract CFBundleVersion raw "$dir/MacManager.app/Contents/Info.plist")" == "$version" ]]
(cd "$dir" && shasum -a 256 -c "$name.sha256")
sign() {
  if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    printf '%s\n' "$SPARKLE_PRIVATE_KEY" | env -u SPARKLE_PRIVATE_KEY "$tool" --ed-key-file - "$@"
  elif [[ -z "${CI:-}" ]]; then
    "$tool" --account org.macmanager.MacManager "$@"
  else
    echo "Missing Sparkle signing key" >&2
    return 1
  fi
}
signature=$(sign -p "$zip")
public_key=$(plutil -extract SUPublicEDKey raw "$dir/MacManager.app/Contents/Info.plist")
env -u SPARKLE_PRIVATE_KEY swift scripts/verify-update.swift "$public_key" "$signature" "$zip"
cat > "$dir/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>MacManager</title>
    <sparkle:bundleIdentifier>org.macmanager.MacManager</sparkle:bundleIdentifier>
    <item>
      <title>MacManager $version</title>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/daniaalnadir/MacManager/releases/download/$RELEASE_TAG/$name"
        length="$(stat -f %z "$zip")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
sign "$dir/appcast.xml"
sign --verify "$dir/appcast.xml"
