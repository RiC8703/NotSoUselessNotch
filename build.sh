#!/bin/zsh
# Builds NotSoUselessNotch.app (ad-hoc signed) next to this script.
# Usage: ./build.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")"
CONFIG="${1:-debug}"
swift build -c "$CONFIG"
APP="NotSoUselessNotch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp ".build/$CONFIG/NotSoUselessNotch" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
codesign --force --sign - --identifier dev.notsouseless.notch "$APP"
echo "Built $APP ($CONFIG)"
