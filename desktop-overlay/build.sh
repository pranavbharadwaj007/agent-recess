#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$SCRIPT_DIR/build/AgentRecess.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "1/3 Building webview-ui..."
npm --prefix "$REPO_ROOT/webview-ui" run build >/dev/null

echo "2/3 Compiling native Swift macOS overlay..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES/web"

swiftc -O \
  -framework AppKit \
  -framework WebKit \
  -framework Network \
  "$SCRIPT_DIR/Sources/main.swift" \
  -o "$MACOS/AgentRecess"

echo "3/3 Bundling webview UI and Info.plist..."
cp -R "$REPO_ROOT/webview-ui/dist/." "$RESOURCES/web/"

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>AgentRecess</string>
  <key>CFBundleDisplayName</key>
  <string>AgentRecess</string>
  <key>CFBundleIdentifier</key>
  <string>com.agentrecess.overlay</string>
  <key>CFBundleVersion</key>
  <string>0.1.0</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleExecutable</key>
  <string>AgentRecess</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
</dict>
</plist>
EOF

echo "Built: $APP_DIR"
