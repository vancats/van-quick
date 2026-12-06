#!/bin/bash
set -euo pipefail

REPO="vancats/van-quick-bar"
APP_PATH="/Applications/QuickBar.app"
BUNDLE_ID="me.vancats.quickbar"
PLIST="$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"
FORCE_BUILD=0

if [[ "${1:-}" == "--build" ]]; then
  FORCE_BUILD=1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ARCH="$(uname -m)"

install_from_release() {
  echo "==> Fetching latest release manifest..."
  MANIFEST="$TMP_DIR/latest.json"
  curl -fsSL "https://github.com/${REPO}/releases/latest/download/latest.json" -o "$MANIFEST"

  read -r VERSION ZIP_URL EXPECTED_SHA < <(
    python3 - "$MANIFEST" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
print(d["version"], d["zipUrl"], d.get("sha256", ""))
PY
  )

  echo "==> Downloading QuickBar v${VERSION}..."
  ZIP_FILE="$TMP_DIR/QuickBar.zip"
  curl -fsSL "$ZIP_URL" -o "$ZIP_FILE"

  if [[ -n "$EXPECTED_SHA" ]]; then
    ACTUAL_SHA="$(shasum -a 256 "$ZIP_FILE" | awk '{print $1}')"
    if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
      echo "ERROR: SHA256 mismatch! expected=$EXPECTED_SHA actual=$ACTUAL_SHA" >&2
      exit 1
    fi
    echo "==> SHA256 verified."
  fi

  EXTRACT_DIR="$TMP_DIR/extracted"
  mkdir -p "$EXTRACT_DIR"
  ditto -xk "$ZIP_FILE" "$EXTRACT_DIR"
  codesign --verify --deep --strict "$EXTRACT_DIR/QuickBar.app"

  rm -rf "$APP_PATH"
  cp -R "$EXTRACT_DIR/QuickBar.app" "$APP_PATH"
}

install_from_source() {
  if ! command -v swiftc >/dev/null 2>&1; then
    echo "ERROR: Xcode Command Line Tools required for ${ARCH}. Run: xcode-select --install" >&2
    exit 1
  fi
  echo "==> Cloning and building QuickBar natively for ${ARCH}..."
  git clone --depth 1 "https://github.com/${REPO}.git" "$TMP_DIR/src"
  "$TMP_DIR/src/build.sh" --self-test
}

if [[ "$FORCE_BUILD" -eq 0 && "$ARCH" == "arm64" ]]; then
  install_from_release
else
  install_from_source
fi

xattr -cr "$APP_PATH" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_PATH" 2>/dev/null || true

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>${BUNDLE_ID}</string>
	<key>ProgramArguments</key>
	<array>
		<string>${APP_PATH}/Contents/MacOS/QuickBar</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
	<key>StandardOutPath</key>
	<string>${HOME}/Library/Logs/quickbar.log</string>
	<key>StandardErrorPath</key>
	<string>${HOME}/Library/Logs/quickbar.err.log</string>
</dict>
</plist>
PLIST

UID_NUM="$(id -u)"
launchctl bootout "gui/$UID_NUM/$BUNDLE_ID" 2>/dev/null || true
pkill -x QuickBar 2>/dev/null || true
sleep 1
launchctl bootstrap "gui/$UID_NUM" "$PLIST"
sleep 1

echo "==> Installed and started QuickBar at ${APP_PATH}!"
echo "Tips:"
echo "  1. 如 ⌘+Space 与系统聚焦冲突，请在「系统设置 → 键盘 → 键盘快捷键 → 聚焦」中关闭「显示聚焦搜索」。"
echo "  2. 点击顶部菜单栏放大镜 →「设置…」（或 ⌘+Space 后按 ⌘,）填写有道或大模型翻译 API。"
