#!/usr/bin/env bash
set -euo pipefail

APP_NAME="NotchBar"
BUNDLE_ID="com.notchbar.app"
VERSION="${VERSION:-0.2.0}"
OUT_DIR="build/${APP_NAME}.app"
ICONSET_DIR="build/${APP_NAME}.iconset"

swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"

rm -rf "${OUT_DIR}" "${ICONSET_DIR}"
mkdir -p "${OUT_DIR}/Contents/MacOS" "${OUT_DIR}/Contents/Resources"
cp "${BIN_PATH}" "${OUT_DIR}/Contents/MacOS/${APP_NAME}"

swift scripts/generate_icon.swift "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${OUT_DIR}/Contents/Resources/${APP_NAME}.icns"
rm -rf "${ICONSET_DIR}"

cat > "${OUT_DIR}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>NotchBar captures menu bar icons hidden behind the notch so they can be shown in the dropdown bar.</string>
</dict>
</plist>
EOF

# Prefer Developer ID Application (with hardened runtime for notarization), then Apple Development, then ad-hoc.
SIGN_ID="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')}"
if [[ -z "${SIGN_ID}" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development:/ {print $2; exit}')"
fi
SIGN_ID="${SIGN_ID:--}"

if [[ "${SIGN_ID}" == Developer\ ID\ Application:* ]]; then
    codesign --force --deep --options runtime --timestamp --sign "${SIGN_ID}" "${OUT_DIR}"
else
    codesign --force --deep --sign "${SIGN_ID}" "${OUT_DIR}"
fi
echo "Built ${OUT_DIR} (signed with: ${SIGN_ID})"
