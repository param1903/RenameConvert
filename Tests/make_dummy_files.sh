#!/bin/bash
# Creates the RenameConvert QA test files. Usage: ./Tests/make_dummy_files.sh [target-folder]
# Default target is ~/Desktop. Existing rc-* files are overwritten.
set -euo pipefail

D="${1:-$HOME/Desktop}"
mkdir -p "$D"

if ! command -v magick >/dev/null 2>&1; then
    echo "✗ ImageMagick (magick) is required. brew install imagemagick" >&2
    exit 1
fi

FONT=""
for candidate in \
    /System/Library/Fonts/Supplemental/Arial.ttf \
    /System/Library/Fonts/Supplemental/Helvetica.ttf \
    /System/Library/Fonts/Helvetica.ttc; do
    if [[ -f "$candidate" ]]; then FONT="$candidate"; break; fi
done

text_args() { [[ -n "$FONT" ]] && echo "-font $FONT"; }

# 1 — HEIC (the flagship example)
magick -size 1200x800 gradient:'#1e3c72-#2a5298' $(text_args) -gravity center -pointsize 64 -fill white \
    -annotate +0-40 'RenameConvert' -pointsize 28 -annotate +0+40 'rename me to rc-1-heic.jpg' \
    -quality 80 "$D/rc-1-heic.heic"

# 2 — JPEG (compression tests)
magick -size 1200x800 gradient:'#ff9966-#ff5e62' $(text_args) -gravity center -pointsize 64 -fill white \
    -annotate +0-40 'JPEG test' -pointsize 28 -annotate +0+40 'rename me to rc-2-jpeg+min.jpg' \
    -quality 95 "$D/rc-2-jpeg.jpg"

# 3 — PNG with transparency
magick -size 600x600 xc:none -fill '#ff5a36' -draw 'circle 300,300 300,90' \
    -fill white -draw 'roundrectangle 210,270 390,330 24,24' "$D/rc-3-png.png"

# 4 — WebP
magick -size 800x600 gradient:'#00c6ff-#0072ff' $(text_args) -gravity center -pointsize 48 -fill white \
    -annotate +0+0 'WEBP test' -quality 85 "$D/rc-4-webp.webp"

# 5 — TIFF (deliberately uncompressed / large)
magick -size 900x700 gradient:'#6a11cb-#2575fc' $(text_args) -gravity center -pointsize 54 -fill white \
    -annotate +0+0 'TIFF test' "$D/rc-5-tiff.tiff"

# 6 — JPEG stored sideways with EXIF orientation 6.
# Built the honest way: draw what the photo should LOOK like (portrait, upright text),
# then store those pixels rotated 90° and tag the file so viewers rotate it back.
magick -size 450x900 gradient:'#f7971e-#ffd200' $(text_args) -gravity center -pointsize 44 -fill '#1a1a1a' \
    -annotate +0-150 'UPRIGHT' -pointsize 22 -annotate +0-100 'if this text is readable' \
    -pointsize 22 -annotate +0-66 'the rotation worked' -pointsize 18 -annotate +0+150 'stored sideways + EXIF tag' \
    -quality 92 "$D/rc-6-tilted-look.png"
magick "$D/rc-6-tilted-look.png" -rotate -90 -quality 92 "$D/rc-6-tilted-stored.jpg"

ORIENT_BIN="$(mktemp -t rc-orient)"
ORIENT_SRC="$(mktemp -t rc-orient).swift"
cat > "$ORIENT_SRC" <<'SWIFT'
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3 else { exit(2) }
let src = URL(fileURLWithPath: args[1])
let dst = URL(fileURLWithPath: args[2])
guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let dest = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
exit(CGImageDestinationFinalize(dest) ? 0 : 1)
SWIFT

if swiftc -O "$ORIENT_SRC" -o "$ORIENT_BIN" 2>/dev/null \
    && "$ORIENT_BIN" "$D/rc-6-tilted-stored.jpg" "$D/rc-6-tilted.jpg"; then
    echo "  rc-6-tilted.jpg stored $(magick identify -format '%wx%h' "$D/rc-6-tilted.jpg"), displays as $(magick "$D/rc-6-tilted.jpg" -auto-orient -format '%wx%h' info:)"
else
    echo "... could not write EXIF orientation; leaving rc-6-tilted.jpg unrotated"
    mv "$D/rc-6-tilted-stored.jpg" "$D/rc-6-tilted.jpg"
fi
rm -f "$D/rc-6-tilted-look.png" "$D/rc-6-tilted-stored.jpg" "$ORIENT_BIN" "$ORIENT_SRC"

# 7 — PNG with text (OCR test target)
magick -size 1100x800 xc:white $(text_args) -fill black -gravity center -pointsize 54 \
    -annotate +0-140 'INVOICE 12345' -pointsize 38 -annotate +0-20 'RenameConvert OCR test' \
    -pointsize 34 -annotate +0+60 'Total: 42.00 USD' -fill '#777777' -pointsize 24 \
    -annotate +0+150 'rename me to rc-7-scan+ocr.txt' "$D/rc-7-scan.png"

# 8 & 9 — short video with sound, and an audio file (Milestone 2 targets)
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y \
        -f lavfi -i "testsrc=size=320x240:rate=15:duration=3" \
        -f lavfi -i "sine=frequency=440:duration=3" \
        -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest "$D/rc-8-clip.mov"
    ffmpeg -hide_banner -loglevel error -y \
        -f lavfi -i "sine=frequency=660:duration=3" -c:a aac "$D/rc-9-tone.m4a"
else
    echo "… ffmpeg missing, skipping rc-8-clip.mov and rc-9-tone.m4a"
fi

# 10 — Word document (Milestone 3 target)
if command -v pandoc >/dev/null 2>&1; then
    SRC="$(mktemp).md"
    printf '# RenameConvert document test\n\nRename me to **rc-10-note.md** (Milestone 3, Pandoc).\n' > "$SRC"
    pandoc "$SRC" -o "$D/rc-10-note.docx"
    rm -f "$SRC"
else
    echo "… pandoc missing, skipping rc-10-note.docx"
fi

# 11 — AVIF
magick -size 800x600 gradient:'#11998e-#38ef7d' $(text_args) -gravity center -pointsize 48 -fill white \
    -annotate +0+0 'AVIF test' -quality 60 "$D/rc-11-avif.avif"

# 12 — dots and spaces in the name
magick -size 700x500 gradient:'#8e2de2-#4a00e0' $(text_args) -gravity center -pointsize 40 -fill white \
    -annotate +0+0 'dots and spaces' -quality 85 "$D/rc-12 my.photo.heic"

echo "✓ Test files written to: $D"
ls -1 "$D" | grep '^rc-' | sed 's/^/  /'
