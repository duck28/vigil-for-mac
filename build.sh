#!/bin/bash
# Builds Vigil.app and a disk image to install it, without Xcode or an Apple Developer account.
#
#   ./build.sh            release build -> build/Vigil.app and build/Vigil.dmg
#   ./build.sh debug      debug build (no disk image)
#   ./build.sh install    release build, then copy Vigil.app to /Applications
#
# The app is ad-hoc signed unless you pass a signing identity:
#
#   SIGN_IDENTITY="Developer ID Application: ..." ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-release}"
CONFIG="release"
[ "$MODE" = "debug" ] && CONFIG="debug"
APP="build/Vigil.app"

# Build a universal binary (Apple silicon + Intel) unless ARCHS is overridden.
ARCH_LIST=(${ARCHS:-arm64 x86_64})
WORK_TMP="$(mktemp -d)"
trap 'rm -rf "$WORK_TMP"' EXIT
BINARIES=()
HELPERS=()
for ARCH in "${ARCH_LIST[@]}"; do
    swift build -c "$CONFIG" --triple "$ARCH-apple-macosx14.0"
    BIN_DIR="$(swift build -c "$CONFIG" --triple "$ARCH-apple-macosx14.0" --show-bin-path)"
    BIN_DST="$WORK_TMP/Vigil-$ARCH"
    cp "$BIN_DIR/Vigil" "$BIN_DST"
    cp "$BIN_DIR/VigilBatteryHelper" "$WORK_TMP/helper-$ARCH"
    BINARIES+=("$BIN_DST")
    HELPERS+=("$WORK_TMP/helper-$ARCH")
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
# lipo also accepts a single architecture.
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/Vigil"
lipo -create "${HELPERS[@]}" -output "$APP/Contents/Helpers/VigilBatteryHelper"
chmod +x "$APP/Contents/MacOS/Vigil" "$APP/Contents/Helpers/VigilBatteryHelper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign "${SIGN_IDENTITY:--}" --identifier dev.rollando.vigil.battery "$APP/Contents/Helpers/VigilBatteryHelper"
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP (signed with: ${SIGN_IDENTITY:-ad-hoc})"

if [ "$CONFIG" = "release" ]; then
    STAGE="$WORK_TMP/dmg"
    mkdir -p "$STAGE"
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    rm -f build/Vigil.dmg
    hdiutil create -volname "Vigil" -srcfolder "$STAGE" -fs HFS+ -format UDZO -quiet build/Vigil.dmg
    echo "Built build/Vigil.dmg"
fi

if [ "$MODE" = "install" ]; then
    pkill -x Vigil 2>/dev/null && sleep 1 || true
    rm -rf /Applications/Vigil.app
    cp -R "$APP" /Applications/
    echo "Installed /Applications/Vigil.app"
    open /Applications/Vigil.app
else
    echo "Run it with: open $APP"
fi
