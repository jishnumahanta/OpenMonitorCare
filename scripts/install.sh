#!/bin/bash
# Installs (or updates) OpenMonitorCare from the latest GitHub release.
#
#   curl -fsSL https://raw.githubusercontent.com/jishnumahanta/OpenMonitorCare/main/scripts/install.sh | bash
#
# What it does: downloads OpenMonitorCare.dmg, checks it against the release's SHA256SUMS.txt, copies the app to
# /Applications (or ~/Applications if /Applications isn't writable), and opens it. Pass --cli to also put the
# `openmonitorcare` command on your PATH:
#
#   curl -fsSL https://raw.githubusercontent.com/jishnumahanta/OpenMonitorCare/main/scripts/install.sh | bash -s -- --cli
#
# Files downloaded with curl aren't marked as "downloaded from the internet", so macOS doesn't ask you to approve
# the first launch the way it does for a DMG opened from a browser.
set -euo pipefail

REPO="jishnumahanta/OpenMonitorCare"
BASE="https://github.com/$REPO/releases/latest/download"
WANT_CLI=0
for arg in "$@"; do
    case "$arg" in
        --cli) WANT_CLI=1 ;;
        *) echo "Unknown option: $arg (the only option is --cli)" >&2; exit 2 ;;
    esac
done

say() { printf '\033[1;33m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "OpenMonitorCare is a macOS app."
[ "$(uname -m)" = arm64 ] || fail "OpenMonitorCare needs a Mac with Apple silicon (M1 or later)."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 13 ] || fail "OpenMonitorCare needs macOS 13 Ventura or later."

TMP="$(mktemp -d)"
MOUNT=""
cleanup() {
    [ -n "$MOUNT" ] && hdiutil detach -quiet "$MOUNT" 2>/dev/null || true
    rm -rf "$TMP"
}
trap cleanup EXIT

say "Downloading the latest OpenMonitorCare"
curl -fL --progress-bar -o "$TMP/OpenMonitorCare.dmg" "$BASE/OpenMonitorCare.dmg"
curl -fsSL -o "$TMP/SHA256SUMS.txt" "$BASE/SHA256SUMS.txt"

say "Checking the download"
expected="$(awk '$2 == "OpenMonitorCare.dmg" {print $1}' "$TMP/SHA256SUMS.txt")"
actual="$(shasum -a 256 "$TMP/OpenMonitorCare.dmg" | awk '{print $1}')"
[ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "Checksum mismatch: the download is damaged or not the release's file."

MOUNT="$TMP/mount"
mkdir -p "$MOUNT"
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" "$TMP/OpenMonitorCare.dmg"

DEST_DIR=/Applications
[ -w "$DEST_DIR" ] || { DEST_DIR="$HOME/Applications"; mkdir -p "$DEST_DIR"; }
DEST="$DEST_DIR/OpenMonitorCare.app"

if pgrep -xq OpenMonitorCare; then
    say "Quitting the running copy"
    osascript -e 'quit app id "io.github.jishnumahanta.OpenMonitorCare"' >/dev/null 2>&1 || true
    for _ in $(seq 1 20); do pgrep -xq OpenMonitorCare || break; sleep 0.25; done
fi

say "Installing to $DEST"
rm -rf "$DEST"
ditto "$MOUNT/OpenMonitorCare.app" "$DEST"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Contents/Info.plist")"

if [ "$WANT_CLI" = 1 ]; then
    CLI="$DEST/Contents/Helpers/openmonitorcare"
    BIN_DIR="$HOME/.local/bin"
    for dir in /opt/homebrew/bin /usr/local/bin; do
        if [ -d "$dir" ] && [ -w "$dir" ]; then BIN_DIR="$dir"; break; fi
    done
    mkdir -p "$BIN_DIR"
    ln -sf "$CLI" "$BIN_DIR/openmonitorcare"
    say "Linked the command-line tool: $BIN_DIR/openmonitorcare"
    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) echo "    $BIN_DIR is not on your PATH. Add it:  echo 'export PATH=\"$BIN_DIR:\$PATH\"' >> ~/.zshrc" ;;
    esac
fi

open "$DEST"
say "OpenMonitorCare $version is installed and running. Look for its icon in the menu bar."
