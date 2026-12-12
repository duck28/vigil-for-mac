#!/bin/zsh
# Builds Vigil.app into ./build. Pass --install to copy it to /Applications.
set -euo pipefail

ROOT="${0:A:h:h}"
BUILD="$ROOT/build"
APP="$BUILD/Vigil.app"

cd "$ROOT"
echo "› Compiling (release)…"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/Vigil"

echo "› Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Vigil"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [[ ! -f "$BUILD/AppIcon.icns" || scripts/make-icon.swift -nt "$BUILD/AppIcon.icns" ]]; then
  echo "› Rendering icon…"
  rm -rf "$BUILD/AppIcon.iconset"
  swift scripts/make-icon.swift "$BUILD/AppIcon.iconset" >/dev/null
  iconutil -c icns "$BUILD/AppIcon.iconset" -o "$BUILD/AppIcon.icns"
fi
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "› Signing (ad-hoc)…"
codesign --force --sign - "$APP" >/dev/null

if [[ "${1:-}" == "--install" ]]; then
  echo "› Installing to /Applications…"
  rm -rf /Applications/Vigil.app
  cp -R "$APP" /Applications/
  echo "✓ Installed /Applications/Vigil.app"
else
  echo "✓ Built $APP"
fi
