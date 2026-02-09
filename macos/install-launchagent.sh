#!/usr/bin/env bash
set -euo pipefail

PHONE="${1:-}"
PORT="${2:-9493}"
USER="${SONFB_USER:-root}"
SSH_PORT="${SONFB_SSH_PORT:-22}"
IDENTITY="${SONFB_IDENTITY:-}"

if [ -z "$PHONE" ]; then
  echo "Usage: $0 <phone_ip> [port]" >&2
  exit 1
fi

BIN_DIR="$HOME/.sonfb"
BIN="$BIN_DIR/sonfb-server"
PLIST="$HOME/Library/LaunchAgents/com.khumlong.sonfb.plist"

mkdir -p "$BIN_DIR"

# build if missing
if [ ! -f "$BIN" ]; then
  echo "Building sonfb-server..."
  swiftc "$(dirname "$0")/SonFBAPI.swift" "$(dirname "$0")/sonfb-server.swift" -o "$BIN"
fi

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.khumlong.sonfb</string>
  <key>ProgramArguments</key>
  <array>
    <string>$BIN</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>SONFB_PHONE</key>
    <string>$PHONE</string>
    <key>SONFB_PORT</key>
    <string>$PORT</string>
    <key>SONFB_USER</key>
    <string>$USER</string>
    <key>SONFB_SSH_PORT</key>
    <string>$SSH_PORT</string>
PLIST

if [ -n "$IDENTITY" ]; then
  cat >> "$PLIST" <<PLIST
    <key>SONFB_IDENTITY</key>
    <string>$IDENTITY</string>
PLIST
fi

cat >> "$PLIST" <<PLIST
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$HOME/.sonfb/sonfb-server.log</string>
  <key>StandardErrorPath</key>
  <string>$HOME/.sonfb/sonfb-server.err</string>
</dict>
</plist>
PLIST

launchctl unload "$PLIST" >/dev/null 2>&1 || true
launchctl load "$PLIST"

echo "Installed LaunchAgent. Open: http://$(ipconfig getifaddr en0 2>/dev/null || echo 'YOUR_MAC_IP'):$PORT"
