#!/bin/bash
# Build Sidebox.app.   ./build.sh          -> build/Sidebox.app
#                      ./build.sh install  -> build rồi copy vào /Applications
#                      ./build.sh dmg      -> build rồi đóng gói build/Sidebox-<version>.dmg để cài máy khác
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Sidebox.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Universal: chạy được cả Mac chip Apple (arm64) lẫn Mac Intel (x86_64)
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $ARCH-apple-macos14.0 Sources/*.swift -o "build/Sidebox-$ARCH"
done
lipo -create build/Sidebox-arm64 build/Sidebox-x86_64 -output "$APP/Contents/MacOS/Sidebox"
rm build/Sidebox-arm64 build/Sidebox-x86_64
cp Info.plist "$APP/Contents/"

if [ ! -f build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset
  swift tools/make_icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"

codesign --force --sign - "$APP"
echo "✓ Built $APP (v$VERSION)"

case "${1:-}" in
  install)
    pkill -x Sidebox 2>/dev/null || true
    rm -rf /Applications/Sidebox.app
    cp -R "$APP" /Applications/
    echo "✓ Installed /Applications/Sidebox.app"
    ;;
  dmg)
    STAGE=build/dmg
    DMG="build/Sidebox-$VERSION.dmg"
    rm -rf "$STAGE" "$DMG"
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"   # kéo app thả vào đây để cài
    hdiutil create -volname "Sidebox $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
    rm -rf "$STAGE"
    echo "✓ Packaged $DMG ($(du -h "$DMG" | cut -f1))"
    ;;
esac
