#!/bin/bash
# Builds a distributable FOXNOTCH disk image: Release build, Developer ID
# signature with hardened runtime and secure timestamp, DMG, notarisation and
# stapling. It only produces files in build/dist; it never uploads to GitHub
# or publishes anything (publishing a release is a separate, manual step).
#
# One-time setup on the maintainer's Mac (credentials stay in the keychain, never
# in this repository):
#   1. A "Developer ID Application" certificate in the login keychain.
#   2. xcrun notarytool store-credentials FOXNOTCH_NOTARY \
#        --apple-id <apple-id> --team-id <team-id>   (asks for an app-specific password)
#
# Usage:
#   scripts/build-release.sh                  # signed + notarised DMG
#   scripts/build-release.sh --skip-notarize  # local check with any identity
#
# Environment:
#   FOXNOTCH_SIGN_IDENTITY   codesign identity (default "Developer ID Application")
#   FOXNOTCH_TEAM            team ID for the build (default: from Local.xcconfig)
#   FOXNOTCH_VERSION         version to build (default: MARKETING_VERSION)
#   FOXNOTCH_BUILD           build number (default: CURRENT_PROJECT_VERSION)
#   FOXNOTCH_NOTARY_PROFILE  notarytool keychain profile (default FOXNOTCH_NOTARY)
set -euo pipefail

cd "$(dirname "$0")/.."
IDENTITY="${FOXNOTCH_SIGN_IDENTITY:-Developer ID Application}"
PROFILE="${FOXNOTCH_NOTARY_PROFILE:-FOXNOTCH_NOTARY}"
NOTARIZE=1
[[ "${1:-}" == "--skip-notarize" ]] && NOTARIZE=0

# Built outside the project folder: a synced folder (iCloud Documents) adds
# Finder attributes that invalidate the code signature.
DERIVED="${TMPDIR:-/tmp}/foxnotch-release-build"
APP="$DERIVED/Build/Products/Release/FoxNotch.app"
DIST=build/dist

echo "› Building Release…"
# Universal (Apple silicon and Intel).
BUILD_ARGS=(-project FoxNotch.xcodeproj -scheme FoxNotch -configuration Release
  -destination "generic/platform=macOS" -derivedDataPath "$DERIVED"
  CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$IDENTITY" OTHER_CODE_SIGN_FLAGS=--timestamp
  ENABLE_HARDENED_RUNTIME=YES)
[[ -n "${FOXNOTCH_TEAM:-}" ]] && BUILD_ARGS+=("DEVELOPMENT_TEAM=$FOXNOTCH_TEAM")
[[ -n "${FOXNOTCH_VERSION:-}" ]] && BUILD_ARGS+=("MARKETING_VERSION=$FOXNOTCH_VERSION")
[[ -n "${FOXNOTCH_BUILD:-}" ]] && BUILD_ARGS+=("CURRENT_PROJECT_VERSION=$FOXNOTCH_BUILD")
xcodebuild "${BUILD_ARGS[@]}" clean build | grep -E "error|warning: |\*\* BUILD" || true
[[ -d "$APP" ]] || { echo "Build failed"; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
echo "› FOXNOTCH $VERSION ($BUILD)"

echo "› Checking the signature…"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - --xml "$APP" >/dev/null
codesign -dv "$APP" 2>&1 | grep -E "Authority|TeamIdentifier|flags|Timestamp" || true
lipo -archs "$APP/Contents/MacOS/FoxNotch"

echo "› Making the disk image…"
mkdir -p "$DIST"
STAGE=$(mktemp -d)
ditto "$APP" "$STAGE/FOXNOTCH.app"
ln -s /Applications "$STAGE/Applications"
DMG="$DIST/FOXNOTCH-$VERSION.dmg"
rm -f "$DMG"
# The disk image shows the FOXNOTCH logo as its icon: a read-write image
# gets a custom volume icon (built from the app icon), then is compressed.
ICONSET=$(mktemp -d)/FOXNOTCH.iconset
mkdir -p "$ICONSET"
ICONS=FoxNotch/Resources/Assets.xcassets/AppIcon.appiconset
for size in 16 32 128 256 512; do
  cp "$ICONS/icon_$size.png" "$ICONSET/icon_${size}x${size}.png"
  cp "$ICONS/icon_$((size * 2)).png" "$ICONSET/icon_${size}x${size}@2x.png" 2>/dev/null || true
done
cp "$ICONS/icon_64.png" "$ICONSET/icon_32x32@2x.png"
iconutil -c icns "$ICONSET" -o "$STAGE/.VolumeIcon.icns"
RW=$(mktemp -d)/rw.dmg
hdiutil create -volname "FOXNOTCH $VERSION" -srcfolder "$STAGE" -ov -format UDRW "$RW" >/dev/null
MOUNT=$(hdiutil attach "$RW" -nobrowse -noautoopen | awk -F'\t' '/\/Volumes\// {print $NF}')
SetFile -a C "$MOUNT"
hdiutil detach "$MOUNT" >/dev/null
hdiutil convert "$RW" -format UDZO -o "$DMG" >/dev/null
rm -rf "$STAGE" "$RW" "$(dirname "$ICONSET")"
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [[ $NOTARIZE == 1 ]]; then
  echo "› Notarising (this uploads the DMG to Apple's notary service)…"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
else
  echo "› Skipped notarisation (--skip-notarize): macOS will ask people to confirm before opening the app."
fi

shasum -a 256 "$DMG"
echo "› Done: $DMG"
