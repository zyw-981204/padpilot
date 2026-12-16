#!/bin/bash
# 把 SwiftPM 产物组装成签名的 .app bundle。
#
# 代码签名身份必须【稳定】：TCC（辅助功能授权）绑在证书 + bundle id 上。
# 用 ad-hoc 签名的话，每次重编译都会产生新的 cdhash，导致授权丢失，
# 你就得反复去「隐私与安全性 → 辅助功能」里删了重加。
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="PadPilot"
BUNDLE_ID="dev.evan.padpilot"
VERSION="0.1.0"
# Default to ad-hoc signing ("-") so contributors can build immediately.
# For persistent macOS TCC Accessibility grants across rebuilds, create a
# self-signed Code Signing certificate (e.g. "PadPilot Dev") in Keychain Access
# and run: CODESIGN_IDENTITY="PadPilot Dev" ./package-app.sh --install
IDENTITY="${CODESIGN_IDENTITY:--}"
CONFIG="${BUILD_CONFIG:-release}"
DIST="dist"
APP="$DIST/$APP_NAME.app"

echo "▸ 构建 ($CONFIG)"
swift build -c "$CONFIG" --product "$APP_NAME"
BINARY="$(swift build -c "$CONFIG" --product "$APP_NAME" --show-bin-path)/$APP_NAME"

echo "▸ 组装 bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/$APP_NAME"
[ -f "Resources/$APP_NAME.icns" ] && cp "Resources/$APP_NAME.icns" "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>CFBundleIconFile</key><string>$APP_NAME</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>PadPilot</string>
</dict>
</plist>
PLIST

echo "▸ Signing (identity: $IDENTITY)"
if [[ "$IDENTITY" != "-" ]] && ! security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
  echo "✗ Code signing identity \"$IDENTITY\" not found."
  echo "  Available identities:"
  security find-identity -v -p codesigning
  echo "  Pass CODESIGN_IDENTITY=\"-\" for ad-hoc signing or specify a valid certificate name."
  exit 1
fi
if [[ "$IDENTITY" == "-" ]]; then
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
else
  codesign --force --options runtime --sign "$IDENTITY" "$APP"
fi
codesign --verify --verbose=2 "$APP" 2>&1 | sed 's/^/  /'

echo "▸ 完成: $APP"

if [[ "${1:-}" == "--install" ]]; then
  # Install to /Applications when writable; fall back to ~/Applications
  DEST="/Applications/$APP_NAME.app"
  [ -w /Applications ] || DEST="$HOME/Applications/$APP_NAME.app"
  mkdir -p "$(dirname "$DEST")"
  # 先杀掉在跑的实例，否则复制会失败
  pkill -f "$APP_NAME.app/Contents/MacOS/$APP_NAME" 2>/dev/null || true
  sleep 0.5
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  echo "▸ 已安装: $DEST"
  if [[ "${2:-}" == "--run" ]]; then
    open "$DEST"
    echo "▸ 已启动"
  fi
fi
