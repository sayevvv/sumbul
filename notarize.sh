#!/usr/bin/env bash
# Builds a Developer ID signed Sumbul.app, packs it into a DMG, notarizes and staples it.
#
# One-time setup (needs a paid Apple Developer account):
#   1. Install your "Developer ID Application" certificate in the login keychain.
#   2. xcrun notarytool store-credentials sumbul-notary --apple-id <you@example.com> --team-id <TEAMID>
#
# Usage:
#   SUMBUL_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./notarize.sh
set -euo pipefail

: "${SUMBUL_SIGN_IDENTITY:?Set SUMBUL_SIGN_IDENTITY to your Developer ID Application identity}"
NOTARY_PROFILE="${SUMBUL_NOTARY_PROFILE:-sumbul-notary}"

if [[ "${SUMBUL_SIGN_IDENTITY}" != "Developer ID Application"* ]]; then
    echo "❌ Notarization needs a \"Developer ID Application\" identity, got: ${SUMBUL_SIGN_IDENTITY}" >&2
    exit 1
fi

./build-app.sh

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Sumbul.app/Contents/Info.plist)"
# A fixed name keeps the README link (releases/latest/download/Sumbul.dmg) valid for every release
DMG="Sumbul.dmg"
STAGING="$(mktemp -d)"
APP_ZIP="${STAGING}/Sumbul-app.zip"
DMG_ROOT="${STAGING}/dmg-root"
trap 'rm -rf "${STAGING}"' EXIT

echo "📦 Archiving Sumbul.app (${VERSION}) for notarization..."
ditto -c -k --keepParent Sumbul.app "${APP_ZIP}"

echo "📤 Submitting Sumbul.app to Apple notary service (this can take a few minutes)..."
xcrun notarytool submit "${APP_ZIP}" --keychain-profile "${NOTARY_PROFILE}" --wait

echo "📎 Stapling ticket directly to Sumbul.app (required for offline Gatekeeper validation)..."
xcrun stapler staple Sumbul.app
xcrun stapler validate Sumbul.app
spctl --assess --type execute -vv Sumbul.app

echo "💿 Creating ${DMG} with stapled Sumbul.app..."
mkdir -p "${DMG_ROOT}"
ditto Sumbul.app "${DMG_ROOT}/Sumbul.app"
ln -s /Applications "${DMG_ROOT}/Applications"
rm -f "${DMG}"
hdiutil create -volname "Sumbul" -srcfolder "${DMG_ROOT}" -ov -format UDZO "${DMG}" >/dev/null
codesign --force --timestamp --sign "${SUMBUL_SIGN_IDENTITY}" "${DMG}"

echo "📤 Submitting ${DMG} to Apple notary service..."
xcrun notarytool submit "${DMG}" --keychain-profile "${NOTARY_PROFILE}" --wait

echo "📎 Stapling ticket to ${DMG}..."
xcrun stapler staple "${DMG}"
xcrun stapler validate "${DMG}"

spctl --assess --type open --context context:primary-signature -vv "${DMG}"
echo "✅ Sumbul.app and ${DMG} are signed, notarized, stapled, and ready to distribute."
