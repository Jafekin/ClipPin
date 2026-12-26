#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRATCH_PATH="${1:-${CLIPPIN_SCRATCH_PATH:-/tmp/clippin-build-release}}"
DIST_DIR="$REPO_ROOT/dist"
APP_DIR="$DIST_DIR/ClipPin.app"
INSTALL_DIR="$HOME/Applications/ClipPin.app"

echo "==> Building ClipPin (release) in $SCRATCH_PATH"
swift build -c release --package-path "$REPO_ROOT" --product ClipPin --scratch-path "$SCRATCH_PATH"

BIN_PATH="$SCRATCH_PATH/release/ClipPin"
if [[ ! -f "$BIN_PATH" ]]; then
    BIN_PATH="$SCRATCH_PATH/release/ClipPinApp"
fi
if [[ ! -f "$BIN_PATH" ]]; then
    echo "ERROR: Built executable not found under $SCRATCH_PATH/release/" >&2
    exit 1
fi

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/zh-Hans.lproj" "$APP_DIR/Contents/Resources/zh_CN.lproj"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/ClipPin"
chmod +x "$APP_DIR/Contents/MacOS/ClipPin"

cat > "$APP_DIR/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "ClipPin";
"CFBundleName" = "ClipPin";
STRINGS
cp "$APP_DIR/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" "$APP_DIR/Contents/Resources/zh_CN.lproj/InfoPlist.strings"

echo "==> Generating AppIcon.icns"
swift "$REPO_ROOT/scripts/generate_icon.swift" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh-Hans</string>
    <key>CFBundleDisplayName</key>
    <string>ClipPin</string>
    <key>CFBundleExecutable</key>
    <string>ClipPin</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.jafekin.ClipPin</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>zh_CN</string>
    </array>
    <key>CFBundleName</key>
    <string>ClipPin</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 ClipPin. Pure Native macOS.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>ClipPin 需要屏幕录制权限以进行区域截图、窗口吸附、取色与滚动长截图。</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing $APP_DIR"
codesign --force --deep --sign - "$APP_DIR"

echo "==> Validating plist & signature"
plutil -lint "$APP_DIR/Contents/Info.plist"
codesign --verify --deep --strict "$APP_DIR"

echo "==> Installing to $INSTALL_DIR"
mkdir -p "$HOME/Applications"
rm -rf "$INSTALL_DIR"
ditto "$APP_DIR" "$INSTALL_DIR"

BIN_SIZE="$(ls -lh "$APP_DIR/Contents/MacOS/ClipPin" | awk '{print $5}')"
APP_SIZE="$(du -sh "$APP_DIR" | awk '{print $1}')"
echo "==> Done! Binary: $BIN_SIZE | Bundle: $APP_SIZE | Installed: $INSTALL_DIR"
