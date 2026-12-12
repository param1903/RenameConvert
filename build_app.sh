#!/bin/bash
# Builds RenameConvert with SwiftPM (no Xcode) and packages a standalone .app bundle.
# Usage: ./build_app.sh [--install] [--open]
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="RenameConvert"
VERSION="0.12.20"
BUNDLE_ID="com.param.renameconvert"
EXT_ID="com.param.renameconvert.finderSync"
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

# Finder Sync extension: compiled directly (SwiftPM has no app-extension product) and
# embedded as an .appex. It badges watched-folder items and asks the main app to convert
# over a renameconvert:// URL (see Sources/FinderSyncExtension).
APPEX="${APP_BUNDLE}/Contents/PlugIns/RenameConvertFinderSync.appex"
mkdir -p "${APPEX}/Contents/MacOS"
xcrun swiftc -O -target arm64-apple-macos14.0 -module-name RenameConvertFinderSync \
    -framework FinderSync -framework AppKit \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "Sources/FinderSyncExtension/FinderSyncExtension.swift" \
    -o "${APPEX}/Contents/MacOS/RenameConvertFinderSync"
cat > "${APPEX}/Contents/Info.plist" <<EXTPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME} Finder Extension</string>
    <key>CFBundleExecutable</key>
    <string>RenameConvertFinderSync</string>
    <key>CFBundleIdentifier</key>
    <string>${EXT_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>RenameConvertFinderSync</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleSupportedPlatforms</key>
    <array><string>MacOSX</string></array>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionAttributes</key>
        <dict/>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.FinderSync</string>
        <key>NSExtensionPrincipalClass</key>
        <string>RenameConvertFinderSync.FinderSyncExtension</string>
    </dict>
</dict>
</plist>
EXTPLIST
plutil -lint "${APPEX}/Contents/Info.plist" >/dev/null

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
    <key>CFBundleSupportedPlatforms</key>
    <array><string>MacOSX</string></array>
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
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.param.renameconvert.service</string>
            <key>CFBundleURLSchemes</key>
            <array><string>renameconvert</string></array>
        </dict>
    </array>
    <key>NSHumanReadableCopyright</key>
    <string>Local utility — no warranty. Originals are moved to the Trash, never deleted.</string>
</dict>
</plist>
PLIST

plutil -lint "${APP_BUNDLE}/Contents/Info.plist" >/dev/null

# Sign the nested extension first; the outer signature then seals over it. The
# extension must be sandboxed with the app group — pluginkit hides unsandboxed
# Finder Sync appexes entirely on this macOS (measured 2026-12-10).
EXT_ENTITLEMENTS="$(mktemp "${TMPDIR:-/tmp}/rc-fext-ent.XXXXXX.plist")"
cat > "$EXT_ENTITLEMENTS" <<'ENTPLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.application-groups</key>
    <array>
        <string>group.com.param.renameconvert</string>
    </array>
</dict>
</plist>
ENTPLIST
if /usr/bin/codesign --force --sign - --identifier "$EXT_ID" --entitlements "$EXT_ENTITLEMENTS" "$APPEX" 2>/dev/null; then
    rm -f "$EXT_ENTITLEMENTS"
    echo "▸ Finder Sync extension signed."
else
    rm -f "$EXT_ENTITLEMENTS"
    echo "… extension codesign unavailable, continuing."
fi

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
    pluginkit -a "/Applications/${APP_NAME}.app/Contents/PlugIns/RenameConvertFinderSync.appex" >/dev/null 2>&1 || true
    pluginkit -e use -p com.apple.FinderSync -i "$EXT_ID" >/dev/null 2>&1 || true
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
