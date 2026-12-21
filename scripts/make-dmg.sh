#!/bin/bash
# Packages build/OpenMonitorCare.app (run scripts/build-app.sh first) for a release:
#   build/OpenMonitorCare.dmg     drag-to-Applications disk image, for people
#   build/OpenMonitorCare.zip     the same app zipped, for in-app updates (Sparkle)
#   build/SHA256SUMS.txt          checksums of both
# The file names never change, so https://github.com/<repo>/releases/latest/download/OpenMonitorCare.dmg always
# points at the newest release.
set -euo pipefail

cd "$(dirname "$0")/.."
APP=build/OpenMonitorCare.app
[ -d "$APP" ] || { echo "Build the app first: scripts/build-app.sh" >&2; exit 1; }
codesign --verify --strict --deep "$APP"

DMG=build/OpenMonitorCare.dmg
ZIP=build/OpenMonitorCare.zip
rm -f "$DMG" "$ZIP" build/SHA256SUMS.txt

# The disk image: the app next to a shortcut to /Applications.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/OpenMonitorCare.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "OpenMonitorCare" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"
hdiutil verify -quiet "$DMG"

# The update archive. ditto keeps the framework's symlinks and the signatures intact.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

(cd build && shasum -a 256 OpenMonitorCare.dmg OpenMonitorCare.zip > SHA256SUMS.txt)
cat build/SHA256SUMS.txt
ls -lh "$DMG" "$ZIP" | awk '{print $5, $NF}'
