#!/usr/bin/env bash
set -euo pipefail

APP_NAME="MyNotch"          # SwiftPM product name
DISPLAY_NAME="Sumbul"       # name shown in Finder, Dock and the menu bar
BUNDLE_ID="com.limraymond.sumbul"
BUNDLE_DIR="${DISPLAY_NAME}.app"
CONTENTS_DIR="${BUNDLE_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "🔨 Building ${DISPLAY_NAME} (Release)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"

echo "📦 Creating ${BUNDLE_DIR} bundle..."
rm -rf "${BUNDLE_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${DISPLAY_NAME}"
chmod +x "${MACOS_DIR}/${DISPLAY_NAME}"
cp "Assets/Sumbul.icns" "${RESOURCES_DIR}/Sumbul.icns"

# SwiftPM resource bundle (Companion sprites) must sit in Contents/Resources for Bundle.module
cp -R "$(dirname "${BIN_PATH}")/${APP_NAME}_${APP_NAME}.bundle" "${RESOURCES_DIR}/"

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>Sumbul</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Sumbul uses Apple Events to read and control playback in Apple Music and Spotify.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Sumbul displays your upcoming calendar events inside the notch dashboard.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>Sumbul displays your upcoming calendar events inside the notch dashboard.</string>
</dict>
</plist>
EOF

# Ad-hoc signatures change on every build, so macOS drops Calendar/Automation grants each time.
# A fixed signing certificate (default name "Sumbul Dev") keeps those grants across rebuilds.
# For public releases set SUMBUL_SIGN_IDENTITY to your "Developer ID Application: …" identity, then run ./notarize.sh.
# Hardened runtime is always on so local builds behave like the notarized release (entitlements included).
SIGN_IDENTITY="${SUMBUL_SIGN_IDENTITY:-Sumbul Dev}"
SIGN_FLAGS=(--force --options runtime --entitlements "Sumbul.entitlements")
if [[ "${SIGN_IDENTITY}" == "Developer ID Application"* ]]; then
    SIGN_FLAGS+=(--timestamp)
fi
if security find-certificate -c "${SIGN_IDENTITY}" >/dev/null 2>&1; then
    codesign "${SIGN_FLAGS[@]}" --sign "${SIGN_IDENTITY}" "${BUNDLE_DIR}"
    echo "🔏 Signed with \"${SIGN_IDENTITY}\""
else
    codesign "${SIGN_FLAGS[@]}" --sign - "${BUNDLE_DIR}"
    echo "⚠️  Ad-hoc signed: macOS permissions may need to be re-granted after each build."
    echo "   Create a self-signed Code Signing certificate named \"${SIGN_IDENTITY}\" in Keychain Access to keep them."
fi
codesign --verify --strict "${BUNDLE_DIR}"

echo "✅ Successfully built ${BUNDLE_DIR}!"
echo "👉 Run with: open ${BUNDLE_DIR}"
