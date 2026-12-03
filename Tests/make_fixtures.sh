#!/bin/bash
# Creates one realistic test file per format RenameConvert can read.
#
#   ./Tests/make_fixtures.sh [target-folder]     (default: a temp folder)
#
# The files are deliberately *small* (a couple of seconds of video, a 400x300 picture) so a
# whole matrix of conversions stays quick, and they deliberately *carry metadata* — GPS, camera
# make, a title, an author, a comment — so the privacy checks have something real to remove.
#
# Every file is named `src.<extension>` so the pairing test can find them by extension alone.
set -uo pipefail

D="${1:-${TMPDIR:-/tmp}/renameconvert-fixtures}"
# The script's own directory has to be resolved *before* changing directory, otherwise
# `dirname "$0"` no longer points at Tests/ and the GPS fixture is silently missed.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$D"
cd "$D" || exit 1

missing=""
need() { command -v "$1" >/dev/null 2>&1 || missing="$missing $1"; }
need magick; need ffmpeg; need ffprobe; need pandoc
if [[ -n "$missing" ]]; then
    echo "✗ Missing tools:$missing" >&2
    exit 2
fi

# A font that exists on every Mac, so the text in the pictures is real.
FONT=""
for candidate in \
    /System/Library/Fonts/Supplemental/Arial.ttf \
    /System/Library/Fonts/Supplemental/Helvetica.ttf \
    /System/Library/Fonts/Helvetica.ttc; do
    [[ -f "$candidate" ]] && { FONT="$candidate"; break; }
done
TXT=()
[[ -n "$FONT" ]] && TXT=(-font "$FONT")

say() { printf '  %s\n' "$*"; }

# ---------------------------------------------------------------- pictures
# A base picture with text in it (so OCR has something to read) and a colour gradient.
magick -size 640x480 gradient:'#1e3c72-#f7971e' "${TXT[@]}" -gravity center -pointsize 48 -fill white \
    -annotate +0-40 'RenameConvert' -pointsize 26 -fill '#ffeecc' \
    -annotate +0+30 'INVOICE 12345 — Total 42.00' "$D/base.png" 2>/dev/null

# A photo with real EXIF (GPS, camera make/model, dates) — the privacy fixture.
if [[ -f "$HERE/fixtures/gps.jpg" ]]; then
    cp "$HERE/fixtures/gps.jpg" "$D/src.jpg"
    magick "$D/src.jpg" "$D/src.png" 2>/dev/null
    magick "$D/src.jpg" "$D/src.webp" 2>/dev/null
    magick "$D/src.jpg" "$D/src.heic" 2>/dev/null
    magick "$D/src.jpg" "$D/src.tiff" 2>/dev/null
    magick "$D/src.jpg" "$D/src.gif" 2>/dev/null
    magick "$D/src.jpg" "$D/src.bmp" 2>/dev/null
    magick "$D/src.jpg" "$D/src.avif" 2>/dev/null
    # ImageMagick's ICO writer refuses anything larger than 256×256, so the icon is resized.
    magick "$D/src.jpg" -resize 64x64 "$D/src.ico" 2>/dev/null
else
    magick "$D/base.png" -quality 92 "$D/src.jpg" 2>/dev/null
    for ext in png webp heic tiff gif bmp avif; do
        magick "$D/base.png" "$D/src.$ext" 2>/dev/null
    done
    magick "$D/base.png" -resize 64x64 "$D/src.ico" 2>/dev/null
fi
say "pictures: jpg png webp heic tiff gif bmp avif ico"

# A drawing (librsvg reads it; the app never writes SVG back).
cat > "$D/src.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" width="400" height="300">
  <rect width="400" height="300" fill="#123456"/>
  <circle cx="200" cy="120" r="70" fill="#ffcc00"/>
  <text x="200" y="250" font-family="Helvetica" font-size="28" fill="#ffffff" text-anchor="middle">SVG source</text>
</svg>
SVG

# A layered Photoshop file (readable, never written).
magick -size 400x300 xc:'#204060' -fill '#ff6600' -draw 'rectangle 80,60 320,240' \
    \( -size 400x300 xc:none -fill '#00ffcc' -draw 'circle 200,150 200,80' \) -composite \
    "$D/src.psd" 2>/dev/null
say "drawings: svg psd"

# ---------------------------------------------------------------- video
# One short clip, written into each container the app can read.
mkvideo() { # $1 = output name
    ffmpeg -hide_banner -loglevel error -y \
        -f lavfi -i "testsrc=size=320x240:rate=12:duration=2" \
        -f lavfi -i "sine=frequency=440:duration=2" \
        -metadata title="Secret Title" -metadata artist="Jane Doe" \
        -metadata comment="private note" -metadata date="2020-01-01" -metadata copyright="ACME" \
        -metadata location="+12.34+56.78/" \
        "$@" 2>/dev/null
}
mkvideo -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest "$D/src.mp4"
cp "$D/src.mp4" "$D/src.mov"; cp "$D/src.mp4" "$D/src.m4v"
mkvideo -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest "$D/src.mkv"
mkvideo -c:v libvpx-vp9 -b:v 120k -c:a libopus -shortest "$D/src.webm"
mkvideo -c:v mpeg4 -q:v 5 -c:a libmp3lame -shortest "$D/src.avi"
# Source-only formats (the app reads them but never writes them).
mkvideo -c:v wmv2 -c:a wmav2 -f asf "$D/src.wmv"
mkvideo -c:v flv -c:a mp3 "$D/src.flv"
mkvideo -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest -f mpegts "$D/src.ts"
cp "$D/src.ts" "$D/src.m2ts"
say "video: mp4 mov m4v mkv webm avi wmv flv ts m2ts"

# ---------------------------------------------------------------- audio
mkaudio() { # $1 = output name, rest = codec args
    local out="$1"; shift
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=660:duration=2" \
        -metadata title="Secret Title" -metadata artist="Jane Doe" \
        -metadata comment="private note" -metadata date="2020-01-01" -metadata copyright="ACME" \
        "$@" "$out" 2>/dev/null
}
mkaudio "$D/src.m4a" -c:a aac -b:a 128k
mkaudio "$D/src.aac" -c:a aac -b:a 128k -f adts
mkaudio "$D/src.mp3" -c:a libmp3lame -b:a 192k
mkaudio "$D/src.wav" -c:a pcm_s16le
mkaudio "$D/src.flac" -c:a flac
mkaudio "$D/src.ogg" -c:a libopus -b:a 96k -f ogg
mkaudio "$D/src.opus" -c:a libopus -b:a 96k
mkaudio "$D/src.aiff" -c:a pcm_s16be
say "audio: mp3 m4a aac wav flac ogg opus aiff"

# ---------------------------------------------------------------- documents
# The YAML block gives every document a real author, title and date — the things
# `+privacy` has to remove.
MD="$D/source.md"
cat > "$MD" <<'MD'
---
title: Secret Title
author: Jane Doe
date: 2020-01-01
---

# RenameConvert document test

A paragraph with **bold** and *italic* text, a list:

- first item
- second item

| Column | Value |
|--------|-------|
| Name   | Jane Doe |
| Total  | 42.00  |

Rename me to `note.docx` (or `note.pdf`).
MD

pandoc "$MD" -o "$D/src.docx" 2>/dev/null
pandoc "$MD" -o "$D/src.odt" 2>/dev/null
pandoc "$MD" -o "$D/src.rtf" 2>/dev/null
pandoc "$MD" -o "$D/src.html" --standalone 2>/dev/null
pandoc "$MD" -o "$D/src.epub" 2>/dev/null
pandoc "$MD" -o "$D/src.tex" 2>/dev/null
pandoc "$MD" -o "$D/src.rst" 2>/dev/null
pandoc "$MD" -o "$D/src.org" 2>/dev/null
cp "$MD" "$D/src.md"
cp "$MD" "$D/src.markdown"
cp "$MD" "$D/src.txt"

# A notebook.
cat > "$D/src.ipynb" <<'IPYNB'
{
 "cells": [
  {"cell_type": "markdown", "metadata": {}, "source": ["# Notebook test\n", "Rename me."]},
  {"cell_type": "code", "execution_count": 1, "metadata": {}, "outputs": [],
   "source": ["print('hello')"]}
 ],
 "metadata": {"kernelspec": {"display_name": "Python 3", "language": "python", "name": "python3"},
  "language_info": {"name": "python", "version": "3.11.0"}},
 "nbformat": 4, "nbformat_minor": 5
}
IPYNB

# A PDF with a real author, title and creation date (the privacy fixture).
if command -v tectonic >/dev/null 2>&1; then
    pandoc "$MD" --pdf-engine tectonic -o "$D/src.pdf" 2>/dev/null
else
    printf 'PDF fallback\n' > "$D/src.pdf"
fi

# A legacy Word file (readable through textutil, never written).
if [[ -x /usr/bin/textutil ]]; then
    printf '{\\rtf1\\ansi\\deff0 {\\fonttbl {\\f0 Helvetica;}}\\f0 Legacy Word test.\\par}\n' > "$D/_legacy.rtf"
    /usr/bin/textutil -convert doc -output "$D/src.doc" "$D/_legacy.rtf" 2>/dev/null
    rm -f "$D/_legacy.rtf"
fi
say "documents: md markdown txt docx odt rtf html epub tex rst org ipynb pdf doc"

rm -f "$D/base.png" "$D/source.md"

echo "✓ Fixtures written to: $D"
ls -1 "$D" | sed 's/^/  /'
