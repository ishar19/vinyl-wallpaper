#!/bin/bash
# Builds VinylWallpaper.app and wraps it in a drag-to-Applications disk image.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-1.0}"
VOL="Vinyl Wallpaper"
STAGE="dist/stage"
DMG="dist/VinylWallpaper-$VERSION.dmg"

./build.sh

echo "▸ staging"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R VinylWallpaper.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp README.md "$STAGE/README.md"

echo "▸ building $DMG"
hdiutil create -volname "$VOL" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
echo "✓ $(pwd)/$DMG ($(du -h "$DMG" | cut -f1))"
