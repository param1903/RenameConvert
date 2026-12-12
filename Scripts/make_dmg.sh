#!/bin/bash
# Builds the release disk image: the app, an Applications shortcut, and a short note.
#
#   ./Scripts/make_dmg.sh            -> build/RenameConvert-<version>.dmg
#
# Run ./build_app.sh first (or --install). The app is copied as built, signature included.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' build_app.sh)"
[[ -n "$VERSION" ]] || { echo "✗ Could not read VERSION from build_app.sh"; exit 1; }

APP="build/RenameConvert.app"
[[ -d "$APP" ]] || { echo "✗ $APP is missing. Run ./build_app.sh first."; exit 1; }
[[ -x "$APP/Contents/MacOS/RenameConvert" ]] || { echo "✗ The app bundle has no executable."; exit 1; }

NAME="RenameConvert-${VERSION}"
OUT="build/${NAME}.dmg"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/rc-dmg.XXXXXX")"
MOUNT=""
cleanup() {
    if [[ -n "$MOUNT" ]]; then hdiutil detach "$MOUNT" -quiet 2>/dev/null || true; fi
    rm -rf "$STAGE"
}
trap cleanup EXIT

echo "▸ Staging ${NAME}…"
ROOT="$STAGE/$NAME"
mkdir -p "$ROOT"
ditto "$APP" "$ROOT/RenameConvert.app"
ln -s /Applications "$ROOT/Applications"
cat > "$ROOT/Open Me First.txt" <<'TEXT'
RenameConvert — menu bar file converter

1. Drag RenameConvert.app onto the Applications folder in this window.
2. Open it from Applications. The first time, right-click the app and choose Open
   (it is signed but not notarised, so macOS asks once).
3. There is no Dock icon. Look for the two-arrows symbol in the menu bar.

Rename a file and it becomes what you called it:
    holiday.heic  ->  holiday.jpg
    clip.mov      ->  clip+720p.mp4
    notes.md      ->  notes.pdf

Not sure what to try? The "Try RenameConvert" folder in this window holds
sample files (a photo, a scan, a clip, a song, a note, a voice memo). Copy
them into a folder you tick in Settings, then rename them there.

Originals are moved to the Trash, never deleted. Nothing leaves your Mac.

Requires macOS 14 or later on Apple silicon.
TEXT

# Sample files to try, generated on the spot (see Scripts/make_demo_files.sh).
echo "▸ Adding demo files…"
./Scripts/make_demo_files.sh "$ROOT/Try RenameConvert" >/dev/null

echo "▸ Creating the disk image…"
rm -f "$OUT"
hdiutil create -quiet -volname "RenameConvert $VERSION" -srcfolder "$ROOT" \
    -fs HFS+ -format UDZO -ov "$OUT"

# Prove the image is usable: mount it, read it, and run the app from inside it.
echo "▸ Verifying the image…"
MOUNT="$STAGE/mnt"
mkdir -p "$MOUNT"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$OUT"
[[ -x "$MOUNT/RenameConvert.app/Contents/MacOS/RenameConvert" ]] || {
    echo "✗ The app is missing from the mounted image."; exit 1; }
[[ -L "$MOUNT/Applications" ]] || { echo "✗ The Applications shortcut is missing."; exit 1; }
[[ -f "$MOUNT/Open Me First.txt" ]] || { echo "✗ The note is missing."; exit 1; }
[[ -f "$MOUNT/Try RenameConvert/notes.md" ]] || { echo "✗ The demo files are missing from the mounted image."; exit 1; }
[[ -f "$MOUNT/Try RenameConvert/holiday.heic" ]] || { echo "✗ The demo photo is missing from the mounted image."; exit 1; }
[[ -f "$MOUNT/Try RenameConvert/voice-note.m4a" ]] || { echo "✗ The demo voice memo is missing from the mounted image."; exit 1; }
INSIDE="$("$MOUNT/RenameConvert.app/Contents/MacOS/RenameConvert" --tools 2>&1 | head -1)"
[[ -n "$INSIDE" ]] || { echo "✗ The app inside the image does not run."; exit 1; }
codesign --verify --verbose=2 "$MOUNT/RenameConvert.app" 2>&1 | sed 's/^/   /'
hdiutil detach "$MOUNT" -quiet
MOUNT=""

SIZE="$(du -h "$OUT" | cut -f1 | tr -d ' ')"
echo "✓ $OUT ($SIZE)"
