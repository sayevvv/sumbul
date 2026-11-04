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
trap 'rm -rf "${STAGING}"' EXIT

echo "💿 Creating ${DMG}..."
cp -R Sumbul.app "${STAGING}/"
ln -s /Applications "${STAGING}/Applications"
rm -f "${DMG}"
hdiutil create -volname "Sumbul" -srcfolder "${STAGING}" -ov -format UDZO "${DMG}" >/dev/null
codesign --force --timestamp --sign "${SUMBUL_SIGN_IDENTITY}" "${DMG}"

echo "📤 Submitting to Apple notary service (this can take a few minutes)..."
xcrun notarytool submit "${DMG}" --keychain-profile "${NOTARY_PROFILE}" --wait

echo "📎 Stapling ticket..."
xcrun stapler staple "${DMG}"

spctl --assess --type open --context context:primary-signature -vv "${DMG}"
echo "✅ ${DMG} is signed, notarized and ready to distribute."
