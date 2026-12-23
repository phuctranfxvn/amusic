#!/bin/sh
# Builds build/amusic.app: the SwiftUI app plus the amusic-dl helper in
# Contents/Helpers. Works with Xcode or with the Command Line Tools alone.
#
#   scripts/build-app.sh            # release build for this Mac's architecture
#   CONFIG=debug scripts/build-app.sh
#   UNIVERSAL=1 scripts/build-app.sh  # universal helper (the app needs Xcode for universal)
#   SIGN_ID="Developer ID Application: Name (TEAMID)" scripts/build-app.sh
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CONFIG=${CONFIG:-release}
# Marketing version from the VERSION file; build number from the commit count.
VERSION=${VERSION:-$(cat "$ROOT/VERSION")}
BUILD=${BUILD:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}
OUT="$ROOT/build"
APP="$OUT/amusic.app"

echo "==> amusic-dl"
if [ "${UNIVERSAL:-0}" = 1 ]; then
    make -C "$ROOT/helpers/amusic-dl" universal VERSION="$VERSION"
else
    make -C "$ROOT/helpers/amusic-dl" build VERSION="$VERSION"
fi

echo "==> amusic ($CONFIG)"
cd "$ROOT/app"
swift build -c "$CONFIG" --product amusic
BIN=$(swift build -c "$CONFIG" --product amusic --show-bin-path)/amusic

echo "==> bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/amusic"
cp "$ROOT/helpers/amusic-dl/bin/amusic-dl" "$APP/Contents/Helpers/amusic-dl"
# Icon source: scripts/make-icon.swift (re-run it after changing the design).
cp "$ROOT/app/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# UI translations (en, vi), read by AmusicCore/Localization.swift.
cp -R "$ROOT/app/Resources/Localization/"*.lproj "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>amusic</string>
    <key>CFBundleDisplayName</key><string>amusic</string>
    <key>CFBundleIdentifier</key><string>io.github.amusic</string>
    <key>CFBundleExecutable</key><string>amusic</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>vi</string></array>
    <key>LSMinimumSystemVersion</key><string>27.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Felix VNM · AGPL-3.0</string>
</dict>
</plist>
PLIST

# SIGN_ID="-" (default) is an ad-hoc signature: fine on this Mac, but other Macs
# need "Open Anyway". A "Developer ID Application: …" identity also turns on the
# hardened runtime and a secure timestamp, which notarization requires.
SIGN_ID=${SIGN_ID:--}
sign() {
    if [ "$SIGN_ID" = "-" ]; then
        codesign --force --sign - "$1"
    else
        codesign --force --sign "$SIGN_ID" --options runtime --timestamp "$1"
    fi
}
# Inside out: the helper first, then the bundle that seals it.
sign "$APP/Contents/Helpers/amusic-dl"
sign "$APP"
codesign --verify --strict "$APP"

echo "==> $APP"
