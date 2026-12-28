#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

options=(-c release)
bundle=MacManager.app
if [[ ${1:-} == --universal ]]; then
  options+=(--arch arm64 --arch x86_64)
  bundle=.build/distribution/MacManager.app
elif [[ $# != 0 ]]; then
  echo "Usage: ./build.sh [--universal]" >&2
  exit 1
fi

swift build "${options[@]}" --product MacManager
bin=$(swift build "${options[@]}" --show-bin-path)
app="$bundle/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp "$bin/MacManager" "$app/MacOS/"
sparkle=.build/artifacts/sparkle/Sparkle
mkdir -p "$app/Frameworks"
ditto "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$app/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$app/Resources/Sparkle-LICENSE"
cp Info.plist "$app/"
cp MacManager.icns "$app/Resources/MacManagerPulse.icns"
if [[ ${1:-} == --universal ]]; then
  archs=$(lipo -archs "$app/MacOS/MacManager")
  [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || exit 1
  if [[ -n ${RELEASE_TAG:-} ]]; then
    if [[ ! $RELEASE_TAG =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
      echo "Expected a version tag such as v1.2.3" >&2
      exit 1
    fi
    plutil -replace CFBundleShortVersionString -string "${RELEASE_TAG#v}" "$app/Info.plist"
    plutil -replace CFBundleVersion -string "${RELEASE_TAG#v}" "$app/Info.plist"
  fi
fi
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
touch "$bundle"
