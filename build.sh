#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=MacManager.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
cp .build/release/MacManager "$app/MacOS/"
cp Info.plist "$app/"
cp MacManager.icns "$app/Resources/MacManagerPulse.icns"
codesign --force --sign - MacManager.app
touch MacManager.app
