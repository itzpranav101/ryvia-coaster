#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Coaster.app"
WORK="$ROOT/.build/app-bundle"

echo "==> Compiling (release)"
swift build -c release --product Coaster
BIN="$(swift build -c release --show-bin-path)/Coaster"

echo "==> Drawing the icon"
rm -rf "$WORK"
mkdir -p "$WORK/AppIcon.iconset"
swift "$ROOT/Scripts/make-icon.swift" "$WORK/icon-1024.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/icon-1024.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$WORK/icon-1024.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o "$WORK/AppIcon.icns"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Coaster"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$WORK/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing (ad-hoc)"
if [ "${SANDBOX:-1}" = "1" ]; then
  codesign --force --sign - --entitlements "$ROOT/Resources/Coaster.entitlements" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "==> Done: $APP"
