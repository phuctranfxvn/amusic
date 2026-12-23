#!/bin/sh
# Builds build/amusic-<version>.dmg for installing amusic on other Macs.
#
#   scripts/make-dmg.sh
#       Ad-hoc signed. On another Mac the first launch is blocked: open
#       System Settings → Privacy & Security → Open Anyway, or run
#       xattr -dr com.apple.quarantine /Applications/amusic.app
#
#   SIGN_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=amusic scripts/make-dmg.sh
#       Developer ID signed, notarized and stapled: opens without warnings.
#       Create the profile once with
#       xcrun notarytool store-credentials amusic --apple-id <email> --team-id <TEAMID>
#
# SKIP_BUILD=1 packages the existing build/amusic.app as is.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
VERSION=${VERSION:-$(cat "$ROOT/VERSION")}
SIGN_ID=${SIGN_ID:--}
NOTARY_PROFILE=${NOTARY_PROFILE:-}
APP="$ROOT/build/amusic.app"
DMG="$ROOT/build/amusic-$VERSION.dmg"
STAGE="$ROOT/build/dmg"

if [ -n "$NOTARY_PROFILE" ] && [ "$SIGN_ID" = "-" ]; then
    echo "NOTARY_PROFILE needs SIGN_ID set to a Developer ID Application identity" >&2
    exit 2
fi

if [ "${SKIP_BUILD:-0}" != 1 ]; then
    SIGN_ID="$SIGN_ID" VERSION="$VERSION" "$ROOT/scripts/build-app.sh"
fi
[ -d "$APP" ] || { echo "missing $APP" >&2; exit 1; }

echo "==> dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
# ditto keeps the code signature and extended attributes intact.
ditto "$APP" "$STAGE/amusic.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "amusic $VERSION" -srcfolder "$STAGE" \
    -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$STAGE"

if [ "$SIGN_ID" != "-" ]; then
    codesign --force --sign "$SIGN_ID" --timestamp "$DMG"
fi

if [ -n "$NOTARY_PROFILE" ]; then
    echo "==> notarize (takes a few minutes)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature --verbose "$DMG"
fi

echo "==> $DMG"
shasum -a 256 "$DMG"
