#!/bin/bash
# Builds RenameConvert with SwiftPM (no Xcode) and packages a standalone .app bundle.
# Usage: ./build_app.sh [--install] [--open]
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="RenameConvert"
VERSION="0.12.14"
BUNDLE_ID="com.param.renameconvert"
MIN_MACOS="14.0"
APP_BUNDLE="build/${APP_NAME}.app"

INSTALL=0
OPEN_APP=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        --open) OPEN_APP=1 ;;
        *) echo "✗ Unknown option: $arg (use --install and/or --open)" >&2; exit 2 ;;
    esac
done

echo "▸ Building ${APP_NAME} ${VERSION} (release)…"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN="${BIN_DIR}/${APP_NAME}"
if [[ ! -x "$BIN" ]]; then
    echo "✗ Build product not found at ${BIN}" >&2
    exit 1
fi

echo "▸ Packaging ${APP_BUNDLE}…"
rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "$BIN" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

if [[ -f "Assets/AppIcon.icns" ]]; then
    cp "Assets/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
else
    echo "... Assets/AppIcon.icns missing; run: swift Assets/make_icon.swift"
fi

# Menu bar template image (1x + 2x). See Assets/make_icon.swift for how it is produced.
for icon in MenuBarIcon.png MenuBarIcon@2x.png; do
    if [[ -f "Assets/${icon}" ]]; then
        cp "Assets/${icon}" "${APP_BUNDLE}/Contents/Resources/${icon}"
    else
        echo "... Assets/${icon} missing; see Assets/make_icon.swift"
    fi
done

cat > "${APP_BUNDLE}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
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
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Renaming a recording to name.txt turns it into text. Recognition happens on this Mac; the recording is never sent anywhere.</string>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>Convert with RenameConvert</string></dict>
            <key>NSMessage</key><string>renameConvertService</string>
            <key>NSPortName</key><string>RenameConvert</string>
            <key>NSSendFileTypes</key>
            <array><string>public.item</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key>
            <dict><key>default</key><string>Transcribe with RenameConvert</string></dict>
            <key>NSMessage</key><string>renameConvertTranscribe</string>
            <key>NSPortName</key><string>RenameConvert</string>
            <key>NSSendFileTypes</key>
            <array>
                <string>public.audio</string>
                <string>public.movie</string>
                <string>public.video</string>
            </array>
        </dict>
    </array>
    <key>NSHumanReadableCopyright</key>
    <string>Local utility — no warranty. Originals are moved to the Trash, never deleted.</string>
</dict>
</plist>
PLIST

plutil -lint "${APP_BUNDLE}/Contents/Info.plist" >/dev/null

# Ad-hoc signature: keeps TCC (folder access) identity stable between launches.
if /usr/bin/codesign --force --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE" 2>/dev/null; then
    echo "▸ Ad-hoc signed."
else
    echo "… codesign unavailable, continuing unsigned (app still runs)."
fi

echo "▸ Tool check:"
"${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" --tools | sed 's/^/   /'

if [[ $INSTALL -eq 1 ]]; then
    echo "▸ Installing to /Applications…"
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP_BUNDLE" "/Applications/${APP_NAME}.app"
    echo "✓ Installed: /Applications/${APP_NAME}.app"
fi

echo ""
echo "✓ Ready: $(pwd)/${APP_BUNDLE}"

if [[ $OPEN_APP -eq 1 ]]; then
    if [[ $INSTALL -eq 1 ]]; then
        open "/Applications/${APP_NAME}.app"
    else
        open "$APP_BUNDLE"
    fi
fi
