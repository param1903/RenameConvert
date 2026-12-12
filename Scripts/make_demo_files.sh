#!/bin/bash
# Creates a small set of friendly demo files to try RenameConvert on.
#
#   ./Scripts/make_demo_files.sh [target-folder]
#
# Default target: ~/Desktop/Try RenameConvert. Existing files with these names
# are overwritten. Every file is generated on the spot (no downloads, nothing
# taken from anyone) — pictures drawn with ImageMagick, sound with ffmpeg,
# the voice memo spoken by macOS itself. A missing tool skips only its file.
#
# Copy the files into a folder you have ticked in Settings (or use Convert a
# File…, drag them onto the popover, or right-click → Convert), then rename:
#   holiday.heic       -> holiday.jpg        (or holiday+min.jpg, holiday.pdf)
#   invoice-scan.png   -> invoice-scan+ocr.txt
#   clip.mov           -> clip.mp4  /  clip+mute.mp4  /  clip.mp3
#   song.wav           -> song.mp3
#   notes.md           -> notes.pdf
#   voice-note.m4a     -> voice-note.txt     (transcription, on-device)
set -uo pipefail

D="${1:-$HOME/Desktop/Try RenameConvert}"
mkdir -p "$D"

FONT=""
for candidate in \
    /System/Library/Fonts/Supplemental/Arial.ttf \
    /System/Library/Fonts/Supplemental/Helvetica.ttf \
    /System/Library/Fonts/Helvetica.ttc; do
    if [[ -f "$candidate" ]]; then FONT="$candidate"; break; fi
done
text_args() { [[ -n "$FONT" ]] && echo "-font $FONT"; }

made=0
skip() { echo "… skipping $1 ($2)"; }

# A holiday photo (HEIC, like an iPhone picture).
if command -v magick >/dev/null 2>&1; then
    magick -size 1200x800 gradient:'#1e3c72-#2a5298' $(text_args) -gravity center \
        -pointsize 64 -fill white -annotate +0-40 'Holiday' \
        -pointsize 28 -annotate +0+40 'rename me to holiday.jpg' \
        -quality 80 "$D/holiday.heic" && made=$((made + 1))
else
    skip holiday.heic "magick missing"
fi

# A scanned invoice (OCR target).
if command -v magick >/dev/null 2>&1; then
    magick -size 1100x800 xc:white $(text_args) -fill black -gravity center \
        -pointsize 54 -annotate +0-140 'INVOICE 12345' \
        -pointsize 38 -annotate +0-20 'RenameConvert OCR demo' \
        -pointsize 34 -annotate +0+60 'Total: 42.00 USD' \
        -fill '#777777' -pointsize 24 -annotate +0+150 'rename me to invoice-scan+ocr.txt' \
        "$D/invoice-scan.png" && made=$((made + 1))
else
    skip invoice-scan.png "magick missing"
fi

# A short clip with sound.
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y \
        -f lavfi -i "testsrc=size=640x360:rate=15:duration=3" \
        -f lavfi -i "sine=frequency=440:duration=3" \
        -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest \
        "$D/clip.mov" && made=$((made + 1))
else
    skip clip.mov "ffmpeg missing"
fi

# A song (a plain tone, honestly).
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y \
        -f lavfi -i "sine=frequency=523.25:duration=4" -c:a pcm_s16le \
        "$D/song.wav" && made=$((made + 1))
else
    skip song.wav "ffmpeg missing"
fi

# A note in Markdown.
cat > "$D/notes.md" <<'MD'
# Notes

A little Markdown file to convert. Rename me to **notes.pdf** (or
`notes.docx`, `notes.html`…) and see what comes out.

- the heading above becomes a title
- this list stays a list

| Item | Price |
|------|-------|
| Demo | free  |
MD
made=$((made + 1))

# A voice memo, spoken by macOS.
VOICE_TMP="$(mktemp "${TMPDIR:-/tmp}/rc-voice.XXXXXX.aiff")"
trap 'rm -f "$VOICE_TMP"' EXIT
if [[ -x /usr/bin/say ]] && command -v ffmpeg >/dev/null 2>&1 \
    && /usr/bin/say -o "$VOICE_TMP" "Hello from RenameConvert. Rename me to voice-note dot text, and I will become written words." 2>/dev/null \
    && ffmpeg -hide_banner -loglevel error -y -i "$VOICE_TMP" -c:a aac "$D/voice-note.m4a"; then
    made=$((made + 1))
else
    skip voice-note.m4a "say/ffmpeg unavailable"
fi

echo "✓ $made demo file(s) in: $D"
ls -1 "$D" | grep -E '^(holiday\.heic|invoice-scan\.png|clip\.mov|song\.wav|notes\.md|voice-note\.m4a)$' | sed 's/^/  /'
echo "Copy them into a watched folder (Settings → Folders), then rename to convert."
