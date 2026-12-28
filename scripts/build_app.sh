#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(cat "$REPO_ROOT/VERSION")"
if [[ ! "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "VERSION must contain a numeric version such as 1.0.0" >&2
    exit 1
fi
ARCHIVE=false
if [[ "${1:-}" == "--archive" ]]; then
    ARCHIVE=true
    shift
fi
SCRATCH_PATH="${1:-${CLIPPIN_SCRATCH_PATH:-/tmp/clippin-build-release}}"
DIST_DIR="$REPO_ROOT/dist"
APP_DIR="$DIST_DIR/ClipPin.app"
INSTALL_DIR="$HOME/Applications/ClipPin.app"
# Pin the certificate, not its display name. Self-signed identities are
# intentionally absent from "security find-identity -v" (trusted only).
RELEASE_IDENTITY="97BFB95972D68EA9CD3C9973F010001C75CDDB16"
IDENTITY="$RELEASE_IDENTITY"
SIGN_ARGS=()
if [[ -n "${CLIPPIN_SIGNING_KEYCHAIN:-}" ]]; then
    SIGN_ARGS=(--keychain "$CLIPPIN_SIGNING_KEYCHAIN")
elif ! security find-identity -p codesigning | grep -F "$IDENTITY" >/dev/null; then
    if [[ "${CLIPPIN_REQUIRE_RELEASE_SIGNING:-0}" == 1 ]]; then
        echo "ClipPin release signing certificate is missing." >&2
        exit 1
    fi
    echo "==> No release identity. Using ad-hoc signing for a local build."
    IDENTITY=-
fi

build_binary() {
    local scratch="$1"
    shift
    local args=(-c release --package-path "$REPO_ROOT" --product ClipPin --scratch-path "$scratch" "$@")
    swift build "${args[@]}" >&2 || return 1
    local bin_dir
    bin_dir="$(swift build "${args[@]}" --show-bin-path)" || return 1
    printf '%s/ClipPin\n' "$bin_dir"
}

verify_universal() {
    local arch
    for arch in arm64 x86_64; do
        xcrun lipo "$1" -verify_arch "$arch"
    done
}

echo "==> Building ClipPin $VERSION in $SCRATCH_PATH"
if [[ "$ARCHIVE" == true ]]; then
    ARM_BIN="$(build_binary "$SCRATCH_PATH/arm64" --triple arm64-apple-macosx14.0)"
    INTEL_BIN="$(build_binary "$SCRATCH_PATH/x86_64" --triple x86_64-apple-macosx14.0)"
    BIN_PATH="$SCRATCH_PATH/ClipPin-universal"
    xcrun lipo -create "$ARM_BIN" "$INTEL_BIN" -output "$BIN_PATH"
    verify_universal "$BIN_PATH"
    SPARKLE_DIR="$SCRATCH_PATH/arm64/artifacts/sparkle/Sparkle"
else
    BIN_PATH="$(build_binary "$SCRATCH_PATH")"
    SPARKLE_DIR="$SCRATCH_PATH/artifacts/sparkle/Sparkle"
fi

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/zh-Hans.lproj" "$APP_DIR/Contents/Resources/zh_CN.lproj"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/ClipPin"
chmod +x "$APP_DIR/Contents/MacOS/ClipPin"
cp "$REPO_ROOT/LICENSE" "$APP_DIR/Contents/Resources/LICENSE"
cp "$SPARKLE_DIR/LICENSE" "$APP_DIR/Contents/Resources/Sparkle-LICENSE"
FRAMEWORK="$APP_DIR/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP_DIR/Contents/Frameworks"
ditto "$SPARKLE_DIR/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$FRAMEWORK"
verify_universal "$FRAMEWORK/Sparkle"

cat > "$APP_DIR/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "ClipPin";
"CFBundleName" = "ClipPin";
STRINGS
cp "$APP_DIR/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" "$APP_DIR/Contents/Resources/zh_CN.lproj/InfoPlist.strings"

echo "==> Generating AppIcon.icns"
swiftc "$REPO_ROOT/Sources/ClipPinCore/AppIconStyle.swift" "$REPO_ROOT/scripts/generate_icon.swift" \
    -o "$SCRATCH_PATH/generate_icon"
"$SCRATCH_PATH/generate_icon" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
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
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>SUFeedURL</key>
    <string>https://github.com/Jafekin/ClipPin/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>+xDIFqcfKSQYjuHJahi7M68RflgcbD/sU92zhCnJFKE=</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUAutomaticallyUpdate</key>
    <true/>
    <key>SUScheduledCheckInterval</key>
    <integer>21600</integer>
    <key>SURequireSignedFeed</key>
    <true/>
    <key>SUVerifyUpdateBeforeExtraction</key>
    <true/>
    <key>SUAllowsPackageUpdates</key>
    <false/>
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

echo "==> Signing $APP_DIR"
sign() {
    codesign --force --sign "$IDENTITY" --timestamp=none ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} "$@"
}
if [[ "$IDENTITY" != - ]]; then
    SPARKLE="$FRAMEWORK/Versions/B"
    sign -o runtime "$SPARKLE/XPCServices/Installer.xpc"
    sign -o runtime --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
    sign -o runtime "$SPARKLE/Autoupdate"
    sign -o runtime "$SPARKLE/Updater.app"
    sign "$FRAMEWORK"
fi
sign "$APP_DIR"

echo "==> Validating plist & signature"
plutil -lint "$APP_DIR/Contents/Info.plist"
codesign --verify --deep --strict "$APP_DIR"
if [[ "$IDENTITY" != - ]]; then
    codesign --verify --strict --all-architectures -R="identifier \"com.jafekin.ClipPin\" and certificate leaf = H\"$RELEASE_IDENTITY\"" "$APP_DIR"
fi

if [[ "$ARCHIVE" == true ]]; then
    cd "$DIST_DIR"
    ZIP="ClipPin-$VERSION-macOS-universal.zip"
    VERIFY_DIR="$(mktemp -d)"
    trap 'rm -rf "$VERIFY_DIR"' EXIT
    ditto -c -k --keepParent "$APP_DIR" "$VERIFY_DIR/$ZIP"
    ditto -x -k "$VERIFY_DIR/$ZIP" "$VERIFY_DIR/extracted"
    EXTRACTED="$VERIFY_DIR/extracted/ClipPin.app"
    codesign --verify --deep --strict "$EXTRACTED"
    verify_universal "$EXTRACTED/Contents/MacOS/ClipPin"
    mv "$VERIFY_DIR/$ZIP" "$ZIP"
    shasum -a 256 "$ZIP" > "$ZIP.sha256"
    shasum -a 256 -c "$ZIP.sha256"
    echo "==> Created $DIST_DIR/$ZIP and $ZIP.sha256"
    exit 0
fi

echo "==> Installing to $INSTALL_DIR"
mkdir -p "$HOME/Applications"
rm -rf "$INSTALL_DIR"
ditto "$APP_DIR" "$INSTALL_DIR"

BIN_SIZE="$(du -h "$APP_DIR/Contents/MacOS/ClipPin" | awk '{print $1}')"
APP_SIZE="$(du -sh "$APP_DIR" | awk '{print $1}')"
echo "==> Done! Binary: $BIN_SIZE | Bundle: $APP_SIZE | Installed: $INSTALL_DIR"
