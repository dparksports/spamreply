#!/bin/bash
# Assembles a double-clickable SpamReply.app from the SwiftPM release build.
# Usage: ./make-app.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-release}"
VERSION="$(git describe --tags --abbrev=0 2>/dev/null || echo v1.0.0)"
VERSION="${VERSION#v}"
swift build -c "$CONFIG"

APP="build/SpamReply.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

cp ".build/$CONFIG/SpamReply" "$APP/Contents/MacOS/SpamReply"
mkdir -p "$APP/Contents/Resources"
cp "Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>SpamReply</string>
    <key>CFBundleDisplayName</key><string>SpamReply</string>
    <key>CFBundleIdentifier</key><string>com.spamreply.app</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleExecutable</key><string>SpamReply</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>SpamReply controls Apple Mail to send your CCPA opt-out letters and phishing reports through your own mail accounts.</string>
</dict>
</plist>
PLIST

# Ad-hoc sign so macOS attributes TCC prompts (Mail automation) to this bundle.
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

echo
echo "Built $APP (v${VERSION})"
echo "Open it with: open $APP"
