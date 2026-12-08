#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="QuickBar"
BUNDLE_ID="me.vancats.quickbar"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
APP_PATH="/Applications/${APP_NAME}.app"
UNIVERSAL=0
BUILD_DMG=0
BUILD_ZIP=0
DO_RESTART=0
DO_SELFTEST=0

usage() {
  cat <<'EOF'
Usage: ./build.sh [options]
  --output <path>   Output .app path (default: /Applications/QuickBar.app)
  --universal       Build arm64 + x86_64 universal binary (requires SDK support)
  --dmg             Also package dist/QuickBar.dmg for drag-and-drop install
  --zip             Also package dist/QuickBar.zip + .sha256 for GitHub Release updates
  --restart         Restart QuickBar after build (or launch it if not running)
  --self-test       Run built-in self-test after build
  -h, --help        Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output)
      APP_PATH="$2"
      shift 2
      ;;
    --universal)
      UNIVERSAL=1
      shift
      ;;
    --dmg)
      BUILD_DMG=1
      shift
      ;;
    --zip)
      BUILD_ZIP=1
      shift
      ;;
    --restart)
      DO_RESTART=1
      shift
      ;;
    --self-test)
      DO_SELFTEST=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 1
      ;;
  esac
done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

SOURCES=(
  "$ROOT/Sources/Config.swift"
  "$ROOT/Sources/MathCalculator.swift"
  "$ROOT/Sources/CurrencyConverter.swift"
  "$ROOT/Sources/QuickTools.swift"
  "$ROOT/Sources/YoudaoTranslator.swift"
  "$ROOT/Sources/SearchEngine.swift"
  "$ROOT/Sources/UpdateManager.swift"
  "$ROOT/Sources/SettingsWindow.swift"
  "$ROOT/Sources/MainApp.swift"
)

FRAMEWORKS=(
  -framework AppKit
  -framework Carbon
  -framework CoreServices
  -framework CryptoKit
  -framework Foundation
)

mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"

if [[ "$UNIVERSAL" -eq 1 ]]; then
  echo "Building universal binary (arm64 + x86_64)..."
  swiftc -O -target arm64-apple-macosx13.0 "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$TMP_DIR/${APP_NAME}_arm64"
  swiftc -O -target x86_64-apple-macosx13.0 "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$TMP_DIR/${APP_NAME}_x86_64"
  lipo -create -output "$APP_PATH/Contents/MacOS/$APP_NAME" \
    "$TMP_DIR/${APP_NAME}_arm64" "$TMP_DIR/${APP_NAME}_x86_64"
else
  ARCH="$(uname -m)"
  echo "Building native binary (${ARCH})..."
  swiftc -O "${FRAMEWORKS[@]}" "${SOURCES[@]}" -o "$APP_PATH/Contents/MacOS/$APP_NAME"
fi

echo "Generating AppIcon.icns..."
ICONSET_DIR="$TMP_DIR/AppIcon.iconset"
swift "$ROOT/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_PATH/Contents/Resources/AppIcon.icns"

printf 'APPL????' > "$APP_PATH/Contents/PkgInfo"

cat > "$APP_PATH/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>zh_CN</string>
	<key>CFBundleDisplayName</key>
	<string>${APP_NAME}</string>
	<key>CFBundleExecutable</key>
	<string>${APP_NAME}</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>${BUNDLE_ID}</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>${APP_NAME}</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>${VERSION}</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.productivity</string>
	<key>LSMinimumSystemVersion</key>
	<string>13.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_PATH"
touch "$APP_PATH"
echo "Built $APP_PATH ($(file -b "$APP_PATH/Contents/MacOS/$APP_NAME"))"

if [[ "$DO_SELFTEST" -eq 1 ]]; then
  echo "Running self-test..."
  "$APP_PATH/Contents/MacOS/$APP_NAME" --self-test
fi

if [[ "$BUILD_ZIP" -eq 1 ]]; then
  mkdir -p "$ROOT/dist"
  ZIP_OUT="$ROOT/dist/${APP_NAME}.zip"
  SHA_OUT="$ROOT/dist/${APP_NAME}.zip.sha256"
  rm -f "$ZIP_OUT" "$SHA_OUT"
  ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_OUT"
  (cd "$ROOT/dist" && shasum -a 256 "${APP_NAME}.zip" > "${APP_NAME}.zip.sha256")
  echo "Packaged $ZIP_OUT (sha256: $(awk '{print $1}' "$SHA_OUT"))"
fi

if [[ "$BUILD_DMG" -eq 1 ]]; then
  mkdir -p "$ROOT/dist"
  DMG_STAGE="$TMP_DIR/dmg-stage"
  DMG_OUT="$ROOT/dist/${APP_NAME}.dmg"
  mkdir -p "$DMG_STAGE"
  cp -R "$APP_PATH" "$DMG_STAGE/${APP_NAME}.app"
  ln -s /Applications "$DMG_STAGE/Applications"
  rm -f "$DMG_OUT"
  hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
  echo "Packaged $DMG_OUT"
fi

if [[ "$DO_RESTART" -eq 1 ]]; then
  UID_NUM="$(id -u)"
  if launchctl print "gui/$UID_NUM/$BUNDLE_ID" >/dev/null 2>&1; then
    launchctl kickstart -k "gui/$UID_NUM/$BUNDLE_ID"
    echo "Restarted LaunchAgent: $BUNDLE_ID"
  else
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 0.5
    open "$APP_PATH"
    echo "Launched $APP_PATH"
  fi
fi
