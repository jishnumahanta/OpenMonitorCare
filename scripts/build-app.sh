#!/bin/bash
# Builds build/OpenMonitorCare.app: the menu-bar app with Sparkle (in-app updates) and the command-line tool inside,
# ad-hoc signed from the inside out.
#
#   scripts/build-app.sh                  version from Support/Info.plist
#   VERSION=0.4.0 scripts/build-app.sh    stamp a version; the build number is derived from it (0.4.0 -> 400)
#
# Layout:
#   Contents/MacOS/OpenMonitorCare             the app
#   Contents/Helpers/openmonitorcare           the CLI (link it onto your PATH; see the README)
#   Contents/Frameworks/Sparkle.framework      updates
#   Contents/Resources/AppIcon.icns
set -euo pipefail

cd "$(dirname "$0")/.."
PLIST_SOURCE=Support/Info.plist
VERSION="${VERSION:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST_SOURCE")}"
if ! [[ "$VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    echo "VERSION must look like 1.2.3, got '$VERSION'" >&2
    exit 1
fi
# Sparkle compares CFBundleVersion, so it must grow with every release: major*10000 + minor*100 + patch.
BUILD="${BUILD:-$((10#${BASH_REMATCH[1]} * 10000 + 10#${BASH_REMATCH[2]} * 100 + 10#${BASH_REMATCH[3]}))}"

swift build -c release --product OpenMonitorCareApp
swift build -c release --product openmonitorcare
BIN="$(swift build -c release --show-bin-path)"

APP=build/OpenMonitorCare.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp "$BIN/OpenMonitorCareApp" "$APP/Contents/MacOS/OpenMonitorCare"
cp "$BIN/openmonitorcare" "$APP/Contents/Helpers/openmonitorcare"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"   # ditto keeps the framework's symlinks
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

PLIST="$APP/Contents/Info.plist"
cp "$PLIST_SOURCE" "$PLIST"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST"
plutil -replace CFBundleVersion -string "$BUILD" "$PLIST"
plutil -lint "$PLIST" >/dev/null

# Nothing from the build machine may ship: no home folders, user names or volume names.
leaks=$(find "$APP" -type f -print0 | xargs -0 strings -a 2>/dev/null | grep -cE '/Volumes/|/Users/' || true)
if [ "$leaks" != "0" ]; then
    echo "The bundle contains $leaks build-machine paths (/Users/… or /Volumes/…); not signing it." >&2
    exit 1
fi

# Ad-hoc signatures, innermost code first. No hardened runtime: with an ad-hoc identity there is no Team ID, and
# library validation would stop the app from loading Sparkle. Distribution without a Developer ID means users
# approve the first launch in System Settings (see the README).
SIGN=(codesign --force --sign - --timestamp=none)
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
"${SIGN[@]}" "$SPARKLE/XPCServices/Installer.xpc"
"${SIGN[@]}" --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
"${SIGN[@]}" "$SPARKLE/Autoupdate"
"${SIGN[@]}" "$SPARKLE/Updater.app"
"${SIGN[@]}" "$APP/Contents/Frameworks/Sparkle.framework"
"${SIGN[@]}" --identifier io.github.jishnumahanta.OpenMonitorCare.cli "$APP/Contents/Helpers/openmonitorcare"
"${SIGN[@]}" "$APP"
codesign --verify --strict --deep "$APP"

echo "Built $APP ($VERSION, build $BUILD)"
echo "Run it:   open $APP"
