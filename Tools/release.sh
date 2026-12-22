#!/bin/bash
# Build, cleanly stage (zero provenance/AppleDouble xattrs), persistently self-sign
# (preserving macOS TCC permissions across updates), verify, and package a Release DMG for Wolmix.
set -euo pipefail

cd "$(dirname "$0")/.."

CERT_NAME="${WOLMIX_SIGN_IDENTITY:-Wolmix Code Signing}"
DERIVED_DATA="${WOLMIX_RELEASE_DD:-/tmp/wolmix-release-dd}"

# Resolve the certificate's SHA-1 fingerprint from the login keychain.
# Never fall back to ad-hoc ("-"), because ad-hoc signatures emit a per-build cdhash DR
# that forces users to re-grant Accessibility and System Audio Recording on every update.
SHA1=$(security find-certificate -c "$CERT_NAME" -Z ~/Library/Keychains/login.keychain-db 2>/dev/null \
    | awk '/SHA-1 hash:/ { print $3; exit }')
if [[ -z "$SHA1" ]]; then
    echo "Error: Signing certificate '$CERT_NAME' not found in login keychain." >&2
    echo "Set WOLMIX_SIGN_IDENTITY or import '$CERT_NAME' into login.keychain-db first." >&2
    exit 1
fi

VERSION=$(awk -F' = ' '/MARKETING_VERSION = / { gsub(/;/, "", $2); print $2; exit }' Wolmix.xcodeproj/project.pbxproj)
if [[ -z "$VERSION" ]]; then
    echo "Error: Could not read MARKETING_VERSION from Wolmix.xcodeproj/project.pbxproj" >&2
    exit 1
fi

echo "==> Building Wolmix v$VERSION (Release)..."
xcodebuild build \
    -project Wolmix.xcodeproj \
    -scheme Wolmix \
    -configuration Release \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED_DATA" \
    -quiet

BUILT_APP="$DERIVED_DATA/Build/Products/Release/Wolmix.app"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

DMG_ROOT="$STAGE/dmg"
mkdir -p "$DMG_ROOT"
APP="$DMG_ROOT/Wolmix.app"
HELPER="$APP/Contents/MacOS/WolmixPluginHost"

echo "==> Staging clean app bundle without extended attributes or resource forks..."
ditto --norsrc --noextattr "$BUILT_APP" "$APP"
xattr -cr "$APP"

echo "==> Signing inside-out with '$CERT_NAME' ($SHA1)..."
codesign --force --sign "$SHA1" \
    --options runtime \
    --entitlements Tools/PluginHost/Host.entitlements \
    --requirements "=designated => identifier \"WolmixPluginHost\" and certificate root = H\"$SHA1\"" \
    "$HELPER"

codesign --force --sign "$SHA1" \
    --options runtime \
    --entitlements Wolmix/Wolmix.entitlements \
    --requirements "=designated => identifier \"jp.tomakura.Wolmix\" and certificate root = H\"$SHA1\"" \
    "$APP"

echo "==> Verifying signature, stable Designated Requirement, and clean metadata..."
codesign --verify --deep --strict --verbose=2 "$APP"
DR=$(codesign -dr - "$APP" 2>&1)
echo "$DR"
if echo "$DR" | grep -qi "cdhash"; then
    echo "Error: Designated Requirement unexpectedly contains cdhash (TCC permissions would reset on update)." >&2
    exit 1
fi
if [[ -n "$(find "$APP" -type f -links +1)" ]]; then
    echo "Error: Unexpected hard-linked files found inside $APP." >&2
    exit 1
fi
xattr -cr "$APP"

echo "==> Packaging clean DMG..."
ln -s /Applications "$DMG_ROOT/Applications"
mkdir -p build
DMG="build/Wolmix-v${VERSION}.dmg"
rm -f "$DMG"
hdiutil create \
    -volname "Wolmix ${VERSION}" \
    -srcfolder "$DMG_ROOT" \
    -ov \
    -format UDZO \
    "$DMG" >/dev/null

codesign --force --sign "$SHA1" "$DMG"

echo "==> Verifying mounted DMG contents..."
MOUNT="$STAGE/mount"
mkdir -p "$MOUNT"
hdiutil attach "$DMG" -mountpoint "$MOUNT" -nobrowse -readonly >/dev/null
trap 'hdiutil detach "$MOUNT" -quiet 2>/dev/null || true; rm -rf "$STAGE"' EXIT
codesign --verify --deep --strict "$MOUNT/Wolmix.app"
hdiutil detach "$MOUNT" -quiet

shasum -a 256 "$DMG"
ls -lh "$DMG"
