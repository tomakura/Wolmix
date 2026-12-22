#!/bin/bash
# Build, persistently self-sign (preserving macOS TCC permissions across updates),
# verify, and package a Release ZIP for Wolmix.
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

APP="$DERIVED_DATA/Build/Products/Release/Wolmix.app"
HELPER="$APP/Contents/MacOS/WolmixPluginHost"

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

echo "==> Verifying signature and stable Designated Requirement..."
codesign --verify --deep --strict --verbose=2 "$APP"
DR=$(codesign -dr - "$APP" 2>&1)
echo "$DR"
if echo "$DR" | grep -qi "cdhash"; then
    echo "Error: Designated Requirement unexpectedly contains cdhash (TCC permissions would reset on update)." >&2
    exit 1
fi

mkdir -p build
ZIP="build/Wolmix-v${VERSION}.zip"
rm -f "$ZIP" build/Wolmix-local.zip
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
cp "$ZIP" build/Wolmix-local.zip
shasum -a 256 "$ZIP"
ls -lh "$ZIP"
