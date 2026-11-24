#!/bin/zsh
# Builds NotSoUselessNotch.app next to this script.
#
# Usage:
#   ./build.sh [debug|release]   build NotSoUselessNotch.app here
#   ./build.sh install           release build, copied to /Applications (where "Open at login"
#                                expects it) and relaunched
#   ./build.sh dist              universal (Apple silicon + Intel) release build, zipped into
#                                dist/NotSoUselessNotch-<version>.zip for sharing
#
# Signing for your own builds: an "Apple Development" certificate if one is in the keychain
# (override with SIGN_IDENTITY=...). A real identity keeps the app's code identity stable across
# rebuilds, so macOS remembers its privacy permissions. Ad-hoc signing (the fallback) gives every
# build a new identity and re-prompts each time.
#
# `dist` is ad-hoc signed by default (DIST_IDENTITY=... to override): a development certificate
# doesn't help on other Macs (only notarization does) and would put your name in the download.
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-debug}"
case "$MODE" in
  debug|release) CONFIG="$MODE" ;;
  install|dist) CONFIG=release ;;
  *) echo "usage: ./build.sh [debug|release|install|dist]" >&2; exit 1 ;;
esac

if [[ "$MODE" == "dist" ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BINARY=".build/apple/Products/Release/NotSoUselessNotch"
else
  swift build -c "$CONFIG"
  BINARY=".build/$CONFIG/NotSoUselessNotch"
fi

APP="NotSoUselessNotch.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"

# The now-playing helper (see Helper/MediaRemoteHelper.m), built for both Mac architectures.
# Prefer Xcode's SDK: the Command Line Tools' clang can't always link against its own SDK.
SDK="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
[[ -d "$SDK" ]] || SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun clang -isysroot "$SDK" -arch arm64 -arch x86_64 -mmacosx-version-min=14.0 -fobjc-arc -O2 \
  -dynamiclib -framework Foundation Helper/MediaRemoteHelper.m -o "$APP/Contents/Resources/MediaRemoteHelper.dylib"

if [[ "$MODE" == "dist" ]]; then
  IDENTITY="${DIST_IDENTITY:--}"
else
  IDENTITY="${SIGN_IDENTITY:-}"
  if [[ -z "$IDENTITY" ]]; then
    # First valid Apple Development identity, by its SHA-1 hash; ad-hoc if there's none.
    IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
    IDENTITY="${IDENTITY:--}"
  fi
fi

codesign --force --sign "$IDENTITY" "$APP/Contents/Resources/MediaRemoteHelper.dylib"
codesign --force --sign "$IDENTITY" --identifier dev.notsouseless.notch "$APP"
if [[ "$IDENTITY" == "-" ]]; then
  echo "Built $APP ($CONFIG), ad-hoc signed"
else
  echo "Built $APP ($CONFIG), signed with a development identity"
fi

case "$MODE" in
  install)
    DEST="/Applications/$APP"
    pkill -x NotSoUselessNotch 2>/dev/null && sleep 0.5 || true
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    open "$DEST"
    echo "Installed to $DEST and launched"
    ;;
  dist)
    VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
    mkdir -p dist
    ZIP="dist/NotSoUselessNotch-$VERSION.zip"
    rm -f "$ZIP"
    # ditto keeps the bundle's signature and symlinks intact (plain zip can break them).
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
    echo "Packaged $ZIP ($(lipo -archs "$APP/Contents/MacOS/NotSoUselessNotch"))"
    ;;
esac
