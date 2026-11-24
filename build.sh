#!/bin/zsh
# Builds NotSoUselessNotch.app next to this script.
# Usage: ./build.sh [debug|release]
#
# Signing: uses an "Apple Development" certificate if one is in the keychain (override with
# SIGN_IDENTITY=...). A real identity keeps the app's code identity stable across rebuilds,
# so macOS remembers its privacy permissions (Automation, Downloads/Desktop/Documents).
# Ad-hoc signing (the fallback) gives every build a new identity and re-prompts each time.
set -euo pipefail
cd "$(dirname "$0")"
CONFIG="${1:-debug}"
swift build -c "$CONFIG"

APP="NotSoUselessNotch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp ".build/$CONFIG/NotSoUselessNotch" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"

# The now-playing helper (see Helper/MediaRemoteHelper.m), built for both Mac architectures.
# Prefer Xcode's SDK: the Command Line Tools' clang can't always link against its own SDK.
SDK="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
[[ -d "$SDK" ]] || SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$APP/Contents/Resources"
xcrun clang -isysroot "$SDK" -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fobjc-arc -O2 \
  -dynamiclib -framework Foundation Helper/MediaRemoteHelper.m -o "$APP/Contents/Resources/MediaRemoteHelper.dylib"

IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  # First valid Apple Development identity, by its SHA-1 hash.
  IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
fi

if [[ -n "$IDENTITY" ]]; then
  codesign --force --sign "$IDENTITY" "$APP/Contents/Resources/MediaRemoteHelper.dylib"
  codesign --force --sign "$IDENTITY" --identifier dev.notsouseless.notch "$APP"
  echo "Built $APP ($CONFIG), signed with a development identity"
else
  codesign --force --sign - "$APP/Contents/Resources/MediaRemoteHelper.dylib"
  codesign --force --sign - --identifier dev.notsouseless.notch "$APP"
  echo "Built $APP ($CONFIG), ad-hoc signed: permissions will re-prompt after each rebuild"
fi
