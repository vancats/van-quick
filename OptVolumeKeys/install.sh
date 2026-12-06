#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DIR="$HOME/Library/Application Support/OptVolumeKeys"
PLIST="$HOME/Library/LaunchAgents/me.vancats.opt-volume-keys.plist"
UID_NUM="$(id -u)"

mkdir -p "$DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cp "$ROOT/main.swift" "$DIR/main.swift"

swiftc -O -framework AppKit -framework Carbon -framework Foundation \
  "$DIR/main.swift" -o "$DIR/opt-volume-keys"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>me.vancats.opt-volume-keys</string>
	<key>ProgramArguments</key>
	<array>
		<string>${DIR}/opt-volume-keys</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>StandardOutPath</key>
	<string>${HOME}/Library/Logs/opt-volume-keys.log</string>
	<key>StandardErrorPath</key>
	<string>${HOME}/Library/Logs/opt-volume-keys.err.log</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$UID_NUM/me.vancats.opt-volume-keys" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$PLIST"
echo "Installed and started me.vancats.opt-volume-keys (Option+F10/F11/F12)"
