#!/usr/bin/env bash
# Builds the app with SwiftPM and wraps the binary into dist/tessera-image-mac.app.
#
#   ./build.sh          build the app bundle
#   ./build.sh --run    build it and launch it
#   ./build.sh --test   run the unit tests
set -euo pipefail
cd "$(dirname "$0")"

PRODUCT="Tessera"
APP_NAME="tessera-image-mac"
BUNDLE_ID="com.sonne120.tessera-image-mac"
VERSION="0.1.0"

if [[ "${1:-}" == "--test" ]]; then
    swift test
    exit 0
fi

swift build -c release --product "$PRODUCT"
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="dist/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f "$BIN_DIR/$PRODUCT" "$APP/Contents/MacOS/$APP_NAME"
cp -f Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                 <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>          <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>           <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>           <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>             <string>AppIcon</string>
    <key>CFBundlePackageType</key>          <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key>   <string>$VERSION</string>
    <key>CFBundleVersion</key>              <string>1</string>
    <key>LSMinimumSystemVersion</key>       <string>14.0</string>
    <key>LSApplicationCategoryType</key>    <string>public.app-category.graphics-design</string>
    <key>NSPrincipalClass</key>             <string>NSApplication</string>
    <key>NSHighResolutionCapable</key>      <true/>
</dict>
</plist>
PLIST

# Ad-hoc signature, enough to run locally.
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "warning: codesign failed, the app may still run"

echo "Built $APP"
if [[ "${1:-}" == "--run" ]]; then
    open "$APP"
fi
