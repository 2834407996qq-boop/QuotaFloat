#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$DIR/QuotaFloat.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
ICONSET="$DIR/AppIcon.iconset"
BASE_PNG="$DIR/icon_1024.png"

# Generate icon if not already built
if [ ! -f "$DIR/AppIcon.icns" ]; then
  swift "$DIR/make_icon.swift" "$BASE_PNG"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$BASE_PNG" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    s2=$((s * 2))
    sips -z $s2 $s2 "$BASE_PNG" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$DIR/AppIcon.icns"
  rm -rf "$ICONSET" "$BASE_PNG"
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES"
cp "$DIR/Info.plist" "$CONTENTS/Info.plist"
cp "$DIR/AppIcon.icns" "$RESOURCES/AppIcon.icns"

swiftc -O \
  -target arm64-apple-macosx13.0 \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  "$DIR/Models.swift" \
  "$DIR/Providers.swift" \
  "$DIR/QuotaView.swift" \
  "$DIR/main.swift" \
  -o "$MACOS/QuotaFloat"

echo "Built: $APP_DIR"

if [ "${INSTALL_TO_APPLICATIONS:-0}" = "1" ]; then
  rm -rf "/Applications/QuotaFloat.app"
  cp -R "$APP_DIR" "/Applications/QuotaFloat.app"
  touch "/Applications/QuotaFloat.app"
  echo "Installed: /Applications/QuotaFloat.app"
fi
