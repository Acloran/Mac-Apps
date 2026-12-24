#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ResourceBar"
# Held here until there is a real release. The installer replaces any installed
# copy whatever its version, so test builds can share a number.
VERSION="0.2.0"
BUILD_NUMBER="3"
BUILD_DIR="$ROOT_DIR/Build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
ZIP_PATH="$BUILD_DIR/$APP_NAME.zip"
PKG_PATH="$BUILD_DIR/$APP_NAME.pkg"
ASSETS_DIR="$ROOT_DIR/Resources"
ICONSET_DIR="$ASSETS_DIR/$APP_NAME.iconset"
ICON_PATH="$ASSETS_DIR/$APP_NAME.icns"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"
mkdir -p "$ASSETS_DIR"
swift Scripts/generate-resourcebar-icon.swift "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$ICON_PATH"

swift build -c release --product "$APP_NAME"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp ".build/release/$APP_NAME" "$MACOS_DIR/$APP_NAME"
cp "$ICON_PATH" "$RESOURCES_DIR/$APP_NAME.icns"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>ResourceBar</string>
    <key>CFBundleIdentifier</key>
    <string>local.resourcebar.monitor</string>
    <key>CFBundleIconFile</key>
    <string>ResourceBar</string>
    <key>CFBundleName</key>
    <string>ResourceBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

chmod +x "$MACOS_DIR/$APP_NAME"

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
fi

rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

rm -f "$PKG_PATH"
PKG_WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$PKG_WORK_DIR"' EXIT
mkdir "$PKG_WORK_DIR/root"
ditto --norsrc --noextattr "$APP_DIR" "$PKG_WORK_DIR/root/$APP_NAME.app"

COMPONENTS="$PKG_WORK_DIR/components.plist"
pkgbuild --analyze --root "$PKG_WORK_DIR/root" "$COMPONENTS" >/dev/null
# Without these, Installer skips an app that is not newer than the installed one,
# or updates a copy it finds somewhere other than /Applications.
plutil -replace 0.BundleIsVersionChecked -bool NO "$COMPONENTS"
plutil -replace 0.BundleIsRelocatable -bool NO "$COMPONENTS"

pkgbuild \
    --root "$PKG_WORK_DIR/root" \
    --component-plist "$COMPONENTS" \
    --install-location "/Applications" \
    --scripts "$ROOT_DIR/Scripts/resourcebar-pkg" \
    --identifier "local.resourcebar.monitor.pkg" \
    --version "$VERSION" \
    "$PKG_PATH"

echo "Built $APP_DIR"
echo "Built $ZIP_PATH"
echo "Built $PKG_PATH"
