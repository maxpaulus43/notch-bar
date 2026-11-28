#!/usr/bin/env bash
set -euo pipefail

APP_NAME="NotchBar"
BUNDLE_ID="com.notchbar.app"
OUT_DIR="build/${APP_NAME}.app"

swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"

rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}/Contents/MacOS"
cp "${BIN_PATH}" "${OUT_DIR}/Contents/MacOS/${APP_NAME}"

cat > "${OUT_DIR}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>NotchBar captures menu bar icons hidden behind the notch so they can be shown in the dropdown bar.</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "${OUT_DIR}"
echo "Built ${OUT_DIR}"
