#!/bin/zsh
# Builds KhzInspect.app (Apple Silicon, release).
#   ./build.sh            → build/KhzInspect.app
#   ./build.sh --install  → also copies it to /Applications
#   ./build.sh --dmg      → also creates build/KhzInspect-v<version>.dmg
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"

APP="$ROOT/build/KhzInspect.app"
WORK="$ROOT/build/work"
rm -rf "$APP" "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK"

echo "▸ Compiling"
swift build -c release --arch arm64
cp "$(swift build -c release --arch arm64 --show-bin-path)/KhzInspect" "$APP/Contents/MacOS/"

echo "▸ Icon"
swift scripts/make_icon.swift Resources/icon >/dev/null
cp Resources/icon/layer_fg.png Resources/icon/layer_bg.png Resources/AppIcon.icon/Assets/
# Classic .icns (all sizes) for macOS 14/15 …
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/icon/icon_full.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) Resources/icon/icon_full.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
# … and an Icon Composer asset for macOS 26+ (no "legacy icon" frame).
if xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$WORK" --platform macosx \
     --minimum-deployment-target 14.0 --app-icon AppIcon \
     --output-partial-info-plist "$WORK/partial.plist" >/dev/null 2>&1; then
  cp "$WORK/Assets.car" "$APP/Contents/Resources/"
else
  echo "  (actool could not compile AppIcon.icon — using .icns only)"
fi

cp Resources/Info.plist "$APP/Contents/Info.plist"

echo "▸ Signing (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

for arg in "$@"; do
  case "$arg" in
    --install)
      rm -rf /Applications/KhzInspect.app
      cp -R "$APP" /Applications/
      echo "✓ Installed to /Applications/KhzInspect.app"
      ;;
    --dmg)
      DMG="$ROOT/build/KhzInspect-v$VERSION.dmg"
      STAGE="$WORK/dmg"
      rm -rf "$STAGE" "$DMG"
      mkdir -p "$STAGE"
      cp -R "$APP" "$STAGE/"
      ln -s /Applications "$STAGE/Applications"
      hdiutil create -volname "KhzInspect" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
      echo "✓ Created $DMG"
      ;;
  esac
done
echo "✓ Built $APP"
