#!/bin/bash
# Builds VinylWallpaper.app — a self-contained, ad-hoc signed menu bar app.
set -euo pipefail
cd "$(dirname "$0")"

APP="VinylWallpaper.app"
BIN=".build/release/VinylWallpaper"

echo "▸ compiling"
swift build -c release

echo "▸ assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/VinylWallpaper"

echo "▸ icon"
rm -rf dist/AppIcon.iconset
mkdir -p dist
"$BIN" --iconset dist/AppIcon.iconset >/dev/null
iconutil -c icns dist/AppIcon.iconset -o AppIcon.icns

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>Vinyl Wallpaper</string>
    <key>CFBundleDisplayName</key>       <string>Vinyl Wallpaper</string>
    <key>CFBundleExecutable</key>        <string>VinylWallpaper</string>
    <key>CFBundleIdentifier</key>        <string>com.ishar.vinylwallpaper</string>
    <key>CFBundleIconFile</key>          <string>AppIcon</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>3.0</string>
    <key>CFBundleVersion</key>           <string>21</string>
    <key>LSMinimumSystemVersion</key>    <string>13.0</string>
    <key>LSUIElement</key>               <true/>
    <key>NSHighResolutionCapable</key>   <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Vinyl Wallpaper reads the track playing in Spotify so it can put the album art on your desktop.</string>
</dict>
</plist>
PLIST

if [ -f AppIcon.icns ]; then cp AppIcon.icns "$APP/Contents/Resources/"; fi

echo "▸ signing"
codesign --force --sign - --identifier com.ishar.vinylwallpaper "$APP" >/dev/null 2>&1

echo "✓ $(pwd)/$APP"
