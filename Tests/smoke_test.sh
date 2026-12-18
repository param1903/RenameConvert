#!/bin/bash
# Smoke test: builds the app, then checks parsing, tool resolution, every engine,
# Trash naming and +keep (via --dry-run/--convert; originals are never destroyed).
set -uo pipefail

cd "$(dirname "$0")/.."

PASS=0
FAIL=0
SKIP=0
ok()   { PASS=$((PASS + 1)); echo "  ✅ $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "  ❌ $1"; }
skip() { SKIP=$((SKIP + 1)); echo "  ⏭ $1"; }
# Run a shell condition; used where the assertion is not a string match.
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
contains() {
    local label="$1" haystack="$2" needle="$3"
    if [[ "$haystack" == *"$needle"* ]]; then ok "$label"; else
        bad "$label — expected text: $needle"
        printf '%s\n' "$haystack" | sed 's/^/      /'
    fi
}

# Run a command with a hard time limit (macOS has no `timeout`). Needed around the installed
# app: an older build handed an unknown flag starts its menu bar and never exits.
bounded() {
    local limit="$1"; shift
    "$@" &
    local child=$! waited=0
    while kill -0 "$child" 2>/dev/null; do
        if (( waited >= limit * 10 )); then kill -9 "$child" 2>/dev/null; wait "$child" 2>/dev/null; return 124; fi
        sleep 0.1; waited=$((waited + 1))
    done
    wait "$child"
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/renameconvert-smoke.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
STAMP="$TMP/.started"
touch "$STAMP"
# CI runners start without a Trash; the app needs one to move originals there.
mkdir -p "$HOME/.Trash" 2>/dev/null
# The privacy fixture is *generated*: the project ships no third-party photograph. It carries
# camera make/model, dates, exposure settings and GPS, so both "removed" and "kept" can be checked.
GPS_FIXTURE="$TMP/rc-gps-fixture.jpg"
if ! python3 Tests/make_gps_fixture.py "$GPS_FIXTURE" > "$TMP/gps-fixture.log" 2>&1; then
    cat "$TMP/gps-fixture.log"; echo "❌ Could not build the GPS fixture (needs magick + python3)"; exit 1
fi
if ! magick identify -verbose "$GPS_FIXTURE" 2>/dev/null | grep -q 'exif:GPSLatitude'; then
    echo "❌ The generated GPS fixture carries no EXIF"; exit 1
fi
echo "▸ 1/25 Building (release)…"
if ! swift build -c release > "$TMP/build.log" 2>&1; then cat "$TMP/build.log"; echo "❌ Build failed"; exit 1; fi
BIN="$(swift build -c release --show-bin-path)/RenameConvert"
[[ -x "$BIN" ]] || { echo "❌ Binary not found at $BIN"; exit 1; }
ok "release binary built"
echo "▸ 2/25 Filename parser…"
OUT="$("$BIN" --parse "clip+mute+5mb.mp4")"
contains "modifiers before extension" "$OUT" "stem: clip"
contains "modifier list" "$OUT" "modifiers: mute, 5mb"
contains "cleaned output name" "$OUT" "output name: clip.mp4"
OUT="$("$BIN" --parse "my.photo+min.jpg")"
contains "dots kept in stem" "$OUT" "stem: my.photo"
contains "output name without modifier" "$OUT" "output name: my.photo.jpg"
OUT="$("$BIN" --parse "photo.heic")"
contains "plain rename keeps name" "$OUT" "output name: photo.heic"
OUT="$("$BIN" --parse "scan+ocr.txt")"
contains "OCR modifier parsed" "$OUT" "modifiers: ocr"
OUT="$("$BIN" --parse "note+keep.pdf")"
contains "keep modifier parsed" "$OUT" "modifiers: keep"
contains "keep modifier cleaned from name" "$OUT" "output name: note.pdf"
OUT="$("$BIN" --parse ".DS_Store" 2>&1)"
contains "hidden files rejected" "$OUT" "is not a convertible filename"
echo "▸ 3/25 Tool resolution (no shell PATH)…"
OUT="$("$BIN" --tools)"
contains "ImageMagick resolved" "$OUT" "magick=/opt/homebrew/bin/magick"
contains "FFmpeg resolved" "$OUT" "ffmpeg=/opt/homebrew/bin/ffmpeg"
echo "▸ 4/25 ImageMagick dry runs…"
if ! magick -size 320x240 gradient:red-blue "$TMP/base.png" 2>"$TMP/magick.log"; then
    cat "$TMP/magick.log"
    echo "❌ Could not create the test image"
    exit 1
fi
magick "$TMP/base.png" "$TMP/real.heic"
probe() {
    local label="$1" file="$2" expected="$3"
    local output probe_file actual
    output="$("$BIN" --dry-run "$file" --keep 2>&1)"
    if ! grep -q "exit code: 0" <<< "$output"; then bad "$label — conversion command failed"; printf '%s\n' "$output" | sed 's/^/      /'; return; fi
    probe_file="$(sed -n 's/^probe file: //p' <<< "$output")"
    actual="$(magick identify -format "%m" "$probe_file" 2>/dev/null)"
    if [[ "$actual" == "$expected" ]]; then
        ok "$label — produced $actual"
    else
        bad "$label — expected $expected, got ${actual:-nothing}"
        printf '%s\n' "$output" | sed 's/^/      /'
    fi
    rm -f "$probe_file"
}
cp "$TMP/base.png" "$TMP/photo.jpg"
probe "PNG data → .jpg" "$TMP/photo.jpg" "JPEG"
cp "$TMP/base.png" "$TMP/photo.webp"; probe "PNG → .webp" "$TMP/photo.webp" "WEBP"
cp "$TMP/base.png" "$TMP/photo.tiff"; probe "PNG → .tiff" "$TMP/photo.tiff" "TIFF"
cp "$TMP/real.heic" "$TMP/scan.jpg"; probe "HEIC data → .jpg" "$TMP/scan.jpg" "JPEG"
cp "$TMP/base.png" "$TMP/photo+min.jpg"
probe "modifier +min accepted" "$TMP/photo+min.jpg" "JPEG"
cp "$TMP/base.png" "$TMP/photo+80.jpg"
OUT="$("$BIN" --dry-run "$TMP/photo+80.jpg" --keep 2>&1)"
contains "quality modifier becomes -quality 80" "$OUT" "-quality 80"
rm -f "$TMP/.renameconvert-dryrun.jpg"
echo "▸ 5/25 Media engine (FFmpeg)…"
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=320x240:rate=15:duration=2" \
        -f lavfi -i "sine=frequency=440:duration=2" \
        -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest "$TMP/clip.mov"
    cp "$TMP/clip.mov" "$TMP/clip+mute+5mb.mp4"
    OUT="$("$BIN" --dry-run "$TMP/clip+mute+5mb.mp4" --keep 2>&1)"
    contains "video: +mute+5mb conversion ran" "$OUT" "exit code: 0"
    PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
    SIZE="$(stat -f%z "$PROBE" 2>/dev/null || echo 0)"
    if (( SIZE > 0 && SIZE < 5000000 )); then ok "video: output under 5 MB ($SIZE bytes)"; else bad "video: output size $SIZE"; fi
    if [[ -z "$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$PROBE" 2>/dev/null)" ]]; then
        ok "video: audio track stripped"
    else
        bad "video: audio track still present"
    fi
    cp "$TMP/clip.mov" "$TMP/clip+200kb.mp4"
    OUT="$("$BIN" --dry-run "$TMP/clip+200kb.mp4" --keep 2>&1)"
    contains "video: size-capped conversion ran" "$OUT" "exit code: 0"
    PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
    SIZE="$(stat -f%z "$PROBE" 2>/dev/null || echo 0)"
    if (( SIZE > 0 && SIZE < 200000 )); then ok "video: 200 kB cap respected ($SIZE bytes)"; else bad "video: $SIZE bytes exceeds the 200 kB cap"; fi
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=1280x720:rate=15:duration=1" \
        -c:v libx264 -pix_fmt yuv420p "$TMP/sizesrc.mp4"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=640x360:rate=15:duration=1" \
        -c:v libx264 -pix_fmt yuv420p "$TMP/smallsrc.mp4"
    for p in 360 480; do
        cp "$TMP/sizesrc.mp4" "$TMP/scale+${p}p.mp4"
        "$BIN" --convert "$TMP/scale+${p}p.mp4" >/dev/null 2>&1
        contains "video +${p}p sets the height" \
            "$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$TMP/scale.mp4" 2>/dev/null)" "$p"
        rm -f "$TMP/scale.mp4"
    done
    # Upscaling is refused by default; +force is the explicit override.
    cp "$TMP/smallsrc.mp4" "$TMP/up+720p.mp4"
    contains "video upscaling is refused" "$("$BIN" --convert "$TMP/up+720p.mp4" 2>&1)" "cannot add detail"
    cp "$TMP/smallsrc.mp4" "$TMP/up+720p+force.mp4"
    "$BIN" --convert "$TMP/up+720p+force.mp4" >/dev/null 2>&1
    contains "+force allows the upscale" \
        "$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$TMP/up.mp4" 2>/dev/null)" "720"

    # Renaming inside the MP4/MOV family is a container change, not a no-op.
    cp "$TMP/clip.mov" "$TMP/rc-remux.mp4"
    OUT="$("$BIN" --convert "$TMP/rc-remux.mp4" 2>&1)"
    contains "mov renamed mp4 is a real MP4" "$(file -b "$TMP/rc-remux.mp4" 2>/dev/null)" "MP4"
    contains "mov renamed mp4 reports the lossless copy" "$OUT" "MOV → MP4"
    check "the remuxed file declares the isom brand" \
        '[[ "$(od -An -tx1 -j8 -N4 "$TMP/rc-remux.mp4" | tr -d " \n")" == "69736f6d" ]]'
    cp "$TMP/sizesrc.mp4" "$TMP/rc-back.mov"
    "$BIN" --convert "$TMP/rc-back.mov" >/dev/null 2>&1
    check "mp4 renamed mov declares the QuickTime brand" \
        '[[ "$(od -An -tx1 -j8 -N4 "$TMP/rc-back.mov" | tr -d " \n")" == "71742020" ]]'
    if ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=160x120:rate=10:duration=1" \
        -c:v prores_ks -profile:v 3 "$TMP/rc-prores-source.mov" 2>/dev/null; then
        cp "$TMP/rc-prores-source.mov" "$TMP/rc-prores.mp4"
        OUT="$("$BIN" --convert "$TMP/rc-prores.mp4" 2>&1)"
        contains "streams an MP4 cannot hold are refused" "$OUT" "without re-encoding"
        contains "the ProRes original is left alone" "$(file -b "$TMP/rc-prores.mp4")" "QuickTime"
    else
        skip "ProRes encoder unavailable — remux refusal not checked"
    fi

    # +min on audio: one rung down a ladder, verified in bytes.
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=3" \
        -ac 2 -c:a libmp3lame -b:a 320k "$TMP/rc-320+min.mp3"
    BEFORE=$(stat -f%z "$TMP/rc-320+min.mp3")
    "$BIN" --convert "$TMP/rc-320+min.mp3" >/dev/null 2>&1
    contains "audio +min steps 320 kbps down to 96" \
        "$(ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of csv=p=0 "$TMP/rc-320.mp3" 2>/dev/null)" "96000"
    check "audio +min really shrank the file" '(( $(stat -f%z "$TMP/rc-320.mp3") < BEFORE ))'
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=3" \
        -ac 2 -c:a libmp3lame -b:a 64k "$TMP/rc-64+min.mp3"
    "$BIN" --convert "$TMP/rc-64+min.mp3" >/dev/null 2>&1
    contains "audio +min steps 64 kbps down to 48" \
        "$(ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of csv=p=0 "$TMP/rc-64.mp3" 2>/dev/null)" "48000"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=3" \
        -ac 1 -c:a libmp3lame -b:a 40k "$TMP/rc-mono+min.mp3"
    "$BIN" --convert "$TMP/rc-mono+min.mp3" >/dev/null 2>&1
    contains "mono audio +min may go to 32 kbps" \
        "$(ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of csv=p=0 "$TMP/rc-mono.mp3" 2>/dev/null)" "32000"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=3" \
        -ac 2 -c:a libmp3lame -b:a 48k "$TMP/rc-floor+min.mp3"
    OUT="$("$BIN" --convert "$TMP/rc-floor+min.mp3" 2>&1)"
    contains "a 48 kbps stereo file is refused by name" "$OUT" "48 kbps stereo floor"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=3" \
        -ac 2 -c:a libmp3lame -b:a 320k "$TMP/rc-explicit+min+128kbps.mp3"
    "$BIN" --convert "$TMP/rc-explicit+min+128kbps.mp3" >/dev/null 2>&1
    contains "an explicit bitrate wins over +min" \
        "$(ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of csv=p=0 "$TMP/rc-explicit.mp3" 2>/dev/null)" "128000"

    # +min on video: at most half the source, verified; refuse when that would be mush.
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc2=size=640x360:rate=30:duration=4" \
        -f lavfi -i "sine=frequency=440:duration=4" -c:v libx264 -preset veryfast -b:v 800k \
        -pix_fmt yuv420p -c:a aac -b:a 64k -shortest "$TMP/rc-video+min.mp4"
    BEFORE=$(stat -f%z "$TMP/rc-video+min.mp4")
    OUT="$("$BIN" --convert "$TMP/rc-video+min.mp4" 2>&1)"
    AFTER=$(stat -f%z "$TMP/rc-video.mp4" 2>/dev/null || echo 0)
    check "video +min is at most half the source" '(( AFTER > 0 && AFTER <= BEFORE / 2 + 4096 ))'
    contains "video +min still produces H.264" \
        "$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of csv=p=0 "$TMP/rc-video.mp4" 2>/dev/null)" "h264"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc2=size=320x240:rate=30:duration=2" \
        -c:v libx264 -preset veryfast -b:v 80k -pix_fmt yuv420p "$TMP/rc-tiny+min.mp4"
    OUT="$("$BIN" --convert "$TMP/rc-tiny+min.mp4" 2>&1)"
    contains "a video already too small for +min is refused" "$OUT" "already small"
    cp "$TMP/clip.mov" "$TMP/rc-frame+min.jpg"
    OUT="$("$BIN" --convert "$TMP/rc-frame+min.jpg" 2>&1)"
    contains "a single frame cannot be +min'd" "$OUT" "single frame"
    cp "$TMP/clip.mov" "$TMP/rc-anim+min.gif"
    OUT="$("$BIN" --convert "$TMP/rc-anim+min.gif" 2>&1)"
    contains "an animated GIF cannot be +min'd" "$OUT" "does not apply to an animated GIF"
    cp "$TMP/clip.mov" "$TMP/rc-movietext+min.txt"
    OUT="$("$BIN" --convert "$TMP/rc-movietext+min.txt" 2>&1)"
    contains "a movie cannot be +min'd into text" "$OUT" "file is text"
    cp "$TMP/rc-64.mp3" "$TMP/rc-soundtext+min.txt"
    OUT="$("$BIN" --convert "$TMP/rc-soundtext+min.txt" 2>&1)"
    contains "a recording cannot be +min'd into text" "$OUT" "file is text"
    cp "$GPS_FIXTURE" "$TMP/rc-photo+min.docx"
    OUT="$("$BIN" --convert "$TMP/rc-photo+min.docx" 2>&1)"
    contains "a photo cannot be +min'd into a document" "$OUT" "embeds the original picture"
    cp "$TMP/rc-video.mp4" "$TMP/rc-miss+10kb.mp4"
    OUT="$("$BIN" --convert "$TMP/rc-miss+10kb.mp4" 2>&1)"
    contains "an impossible video size promise now fails" "$OUT" "larger than the 10 KB target"

    rm -f "$TMP/clip.mov" "$TMP"/.renameconvert-dryrun.*
else
    echo "  … ffmpeg missing, skipping"
fi
echo "▸ 6/25 Document + OCR engines…"
if command -v pandoc >/dev/null 2>&1; then
    printf '# Smoke test\n\nHello **world**.\n' > "$TMP/source.md"
    pandoc "$TMP/source.md" -o "$TMP/source.docx"
    cp "$TMP/source.docx" "$TMP/note.md"
    OUT="$("$BIN" --dry-run "$TMP/note.md" --keep 2>&1)"
    contains "document: docx data → .md" "$OUT" "engine: Pandoc"
    PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
    if grep -q "Hello" "$PROBE" 2>/dev/null; then ok "document: text preserved"; else bad "document: text missing"; fi; rm -f "$PROBE"
else
    echo "  … pandoc missing, skipping"
fi
FONT="$(ls /System/Library/Fonts/Supplemental/Arial.ttf 2>/dev/null || true)"
if [[ -n "$FONT" ]]; then
    magick -size 900x300 xc:white -font "$FONT" -pointsize 64 -fill black -gravity center -annotate +0+0 'INVOICE 12345' "$TMP/scan.png"
    cp "$TMP/scan.png" "$TMP/scan+ocr.txt"
    OUT="$("$BIN" --dry-run "$TMP/scan+ocr.txt" --keep 2>&1)"
    contains "OCR: Vision engine ran" "$OUT" "engine: Apple Vision"
    PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
    if grep -q "INVOICE" "$PROBE" 2>/dev/null; then ok "OCR: text extracted"; else bad "OCR: expected text not found"; fi; rm -f "$PROBE"
else
    echo "  … no usable font, skipping OCR test"
fi
echo "▸ 7/25 Trash naming (originals keep their real format)..."
cp "$TMP/scan.png" "$TMP/trashcheck+min.png"
OUT="$("$BIN" --convert "$TMP/trashcheck+min.png" 2>&1)"
contains "trash: conversion ran" "$OUT" "original in Trash as trashcheck-original.png"
[[ -f "$TMP/trashcheck.png" ]] && ok "trash: converted file is in place" || bad "trash: converted file missing"
[[ -f "$HOME/.Trash/trashcheck-original.png" ]] && ok "trash: original named trashcheck-original.png" || bad "trash: original not found under the expected name"
# A second original with the same target name must not overwrite the first.
cp "$TMP/scan.png" "$TMP/clash-original.png"; cp "$TMP/scan.png" "$TMP/clash+min.png"
"$BIN" --convert "$TMP/clash+min.png" >/dev/null 2>&1
[[ -f "$HOME/.Trash/clash-original 2.png" ]] && ok "trash: name clash gets a number" || bad "trash: clash was not renamed"
rm -f "$HOME/.Trash/trashcheck-original.png" "$HOME/.Trash/clash-original 2.png" "$TMP/trashcheck.png" "$TMP/clash.png" "$TMP/clash-original.png" "$TMP/clash+min.png"
echo "▸ 8/25 +keep leaves the original in place..."
cp "$TMP/scan.png" "$TMP/keeptest+min+keep.png"
OUT="$("$BIN" --convert "$TMP/keeptest+min+keep.png" 2>&1)"
contains "keep: conversion ran" "$OUT" "original kept as keeptest-original.png"
[[ -f "$TMP/keeptest.png" && -f "$TMP/keeptest-original.png" ]] && ok "keep: both files present" || bad "keep: converted or original missing"
[[ -e "$HOME/.Trash/keeptest-original.png" ]] && bad "keep: original went to the Trash" || ok "keep: nothing sent to the Trash"
rm -f "$TMP/keeptest.png" "$TMP/keeptest-original.png"
cp "$TMP/source.docx" "$TMP/keepdoc+keep.pdf"
OUT="$("$BIN" --convert "$TMP/keepdoc+keep.pdf" 2>&1)"
contains "keep: a format change keeps the clean original name" "$OUT" "original kept as keepdoc.docx"
[[ -f "$TMP/keepdoc.docx" && ! -e "$TMP/keepdoc-original.docx" ]] && ok "keep: no -original tag when the names differ" || bad "keep: wrong original name"
if command -v pdffonts >/dev/null 2>&1; then
    FONTS="$(pdffonts "$TMP/keepdoc.pdf" 2>/dev/null)"
    [[ "$FONTS" != *"LMRoman"* ]] && ok "pdf: LaTeX no longer replaces the document's fonts" || bad "pdf: LaTeX fonts still used"
else
    skip "pdf: font inspection (pdffonts is missing — brew install poppler)"
fi
rm -f "$TMP/keepdoc.docx" "$TMP/keepdoc.pdf"
cp "$TMP/scan.png" "$TMP/photo.pdf"
contains "image → PDF goes through ImageMagick + PDFKit" "$("$BIN" --dry-run "$TMP/photo.pdf" 2>&1)" "engine: ImageMagick + PDFKit"
# +min on a photo that becomes a PDF is a real size instruction, not a silent no-op.
cp "$GPS_FIXTURE" "$TMP/rc-plain.pdf"
"$BIN" --convert "$TMP/rc-plain.pdf" >/dev/null 2>&1
cp "$GPS_FIXTURE" "$TMP/rc-small+min.pdf"
"$BIN" --convert "$TMP/rc-small+min.pdf" >/dev/null 2>&1
check "photo → PDF honours +min" '(( $(stat -f%z "$TMP/rc-small.pdf") < $(stat -f%z "$TMP/rc-plain.pdf") ))'
contains "the +min PDF is still a PDF" "$(file -b "$TMP/rc-small.pdf")" "PDF document"
cp "$TMP/scan.png" "$TMP/photo.docx"
contains "photo → Word embeds the picture" "$("$BIN" --dry-run "$TMP/photo.docx" 2>&1)" "exit code: 0"
cp "$TMP/base.png" "$TMP/same2.png"
contains "same-extension rename never re-encodes" "$("$BIN" --convert "$TMP/same2.png" 2>&1)" "No conversion needed"
cp "$TMP/source.docx" "$TMP/report+keep.pdf"
OUT="$("$BIN" --dry-run "$TMP/report+keep.pdf" 2>&1)"
contains "pdf: simple documents print with the macOS text engine" "$OUT" "engine: macOS text engine"
contains "pdf: the print step ran" "$OUT" "exit code: 0"
cp "$TMP/source.docx" "$TMP/typo+pdf.docx"
contains "format used as a modifier is explained" "$("$BIN" --convert "$TMP/typo+pdf.docx" 2>&1)" "is a file format, not a modifier"
[[ -f "$TMP/typo+pdf.docx" ]] && ok "that mistake changes nothing" || bad "typo input was touched"
echo "▸ 9/25 .app bundle…"
if ./build_app.sh > "$TMP/bundle.log" 2>&1; then ok "build_app.sh completed"
else bad "build_app.sh failed"; tail -20 "$TMP/bundle.log" | sed 's/^/      /'; fi
[[ -x "build/RenameConvert.app/Contents/MacOS/RenameConvert" ]] && ok "app bundle contains the executable" || bad "app bundle executable missing"
[[ "$(plutil -extract LSUIElement raw build/RenameConvert.app/Contents/Info.plist 2>/dev/null)" == "true" ]] && ok "LSUIElement is true (menu bar only)" || bad "LSUIElement missing from Info.plist"
[[ -f "build/RenameConvert.app/Contents/Resources/AppIcon.icns" ]] && ok "app icon bundled" || bad "app icon missing"
[[ -f "build/RenameConvert.app/Contents/Resources/MenuBarIcon.png" && -f "build/RenameConvert.app/Contents/Resources/MenuBarIcon@2x.png" ]] && ok "menu bar icon bundled (1x + 2x)" || bad "menu bar icon missing"
contains "tectonic is listed by --tools" "$("$BIN" --tools 2>&1)" "tectonic"
echo "▸ 10/25 New cross-kind conversions..."
printf '# Note\n\nHello world.\n' > "$TMP/note.md"
cp "$TMP/note.md" "$TMP/note.png"
contains "text → picture fits on one page" "$("$BIN" --dry-run "$TMP/note.png" 2>&1)" "exit code: 0"
# ImageMagick reads PDF pages through Ghostscript. When it is missing the row must name
# it — CommandRunner pins PATH, so a missing gs cannot be simulated against the real tool.
contains "a missing Ghostscript is named" \
    "$("$BIN" --explain "magick: FailedToExecuteCommand \`'gs' -sstdout=%stderr -dQUIET' (32512)" 2>&1)" \
    "brew install ghostscript"
contains "unrelated errors get no false hint" \
    "$("$BIN" --explain "magick: unable to open image" 2>&1)" \
    "No specific guidance"
# This used to reuse $TMP/clip.mov after section 5 had already deleted it, so the check
# silently never ran. Build its own clip and inspect the bytes that come out.
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=320x240:rate=15:duration=1" \
        -c:v libx264 -preset ultrafast -pix_fmt yuv420p "$TMP/frame-src.mov"
    cp "$TMP/frame-src.mov" "$TMP/frame.jpg"
    OUT="$("$BIN" --convert "$TMP/frame.jpg" 2>&1)"
    contains "video → picture grabs a real frame" "$(file -b "$TMP/frame.jpg")" "JPEG image data"
    contains "video → picture is reported as a success" "$OUT" "[SUCCESS]"
fi
cp "$TMP/report.pdf" "$TMP/read.pdf" 2>/dev/null; cp "$TMP/source.docx" "$TMP/read2.md"; contains "document wrapper still works" "$("$BIN" --dry-run "$TMP/read2.md" 2>&1)" "exit code: 0"
echo "▸ 11/25 A rename goes through the real router, not just --dry-run..."
cp "$TMP/base.png" "$TMP/renamed.jpg"
OUT="$("$BIN" --convert "$TMP/renamed.jpg" 2>&1)"
contains "png bytes renamed .jpg really become a JPEG" "$(file -b "$TMP/renamed.jpg")" "JPEG image data"
contains "the conversion is reported, not skipped" "$OUT" "PNG → JPG"
magick "$TMP/base.png" "$TMP/base.png" -compress lzw "$TMP/pages.tif" 2>/dev/null
cp "$TMP/pages.tif" "$TMP/pages.pdf"
"$BIN" --convert "$TMP/pages.pdf" >/dev/null 2>&1
contains "multi-page TIFF → PDF keeps every page" "$(file -b "$TMP/pages.pdf")" "2 pages"
# Page choice for a multi-page PDF becoming a picture (`--to --pages` is the chooser's
# headless path; the dialog itself is exercised by hand in the installed app).
mkdir -p "$TMP/pagesrc"
i=1
while [ $i -le 20 ]; do
    case $i in
        1) COLOR=red ;; 2) COLOR=green ;; 3) COLOR=blue ;; 4) COLOR=yellow ;; 5) COLOR=magenta ;;
        6) COLOR=cyan ;; 7) COLOR=orange ;; 8) COLOR=purple ;; 9) COLOR=brown ;; 10) COLOR=pink ;;
        *) COLOR=gray ;;
    esac
    printf -v N "%02d" $i
    magick -size 200x150 xc:$COLOR "$TMP/pagesrc/page$N.png" 2>/dev/null
    i=$((i + 1))
done
magick "$TMP/pagesrc"/page*.png "$TMP/multipage-src.pdf" 2>/dev/null
contains "fixture is a 20-page PDF" "$(file -b "$TMP/multipage-src.pdf")" "20 pages"
cp "$TMP/multipage-src.pdf" "$TMP/clip.pdf"
OUT="$("$BIN" --to jpg "$TMP/clip.pdf" --pages "8-11,20" 2>&1)"
contains "specific pages conversion succeeds" "$OUT" "[SUCCESS]"
contains "specific pages row says how many" "$OUT" "5 pages"
[[ -d "$TMP/clip" ]] && ok "specific pages make a folder named after the file" || bad "specific pages make a folder named after the file"
check "specific pages folder holds 5 pictures" '[[ $(find "$TMP/clip" -type f 2>/dev/null | wc -l | tr -d " ") == "5" ]]'
contains "page-08.jpg is a real JPEG" "$(file -b "$TMP/clip/page-08.jpg" 2>/dev/null)" "JPEG image data"
contains "page-20.jpg is kept and numbered" "$(file -b "$TMP/clip/page-20.jpg" 2>/dev/null)" "JPEG image data"
[[ ! -e "$TMP/clip.jpg" ]] && ok "no single clip.jpg beside the folder" || bad "no single clip.jpg beside the folder"
cp "$TMP/multipage-src.pdf" "$TMP/single.pdf"
OUT="$("$BIN" --to png "$TMP/single.pdf" --pages "8" 2>&1)"
contains "one specific page succeeds" "$OUT" "[SUCCESS]"
contains "one specific page is a PNG" "$(file -b "$TMP/single.png" 2>/dev/null)" "PNG image data"
contains "one specific page is really page 8 (purple)" "$(magick "$TMP/single.png" -resize 1x1 txt: 2>/dev/null)" "(128,0,128)"
[[ ! -d "$TMP/single" ]] && ok "one page makes no folder" || bad "one page makes no folder"
cp "$TMP/multipage-src.pdf" "$TMP/plain.pdf"
OUT="$("$BIN" --to jpg "$TMP/plain.pdf" 2>&1)"
contains "plain conversion still succeeds" "$OUT" "[SUCCESS]"
contains "plain conversion is page 1 (red)" "$(magick "$TMP/plain.jpg" -resize 1x1 txt: 2>/dev/null)" "(254,0,0)"
[[ ! -d "$TMP/plain" ]] && ok "plain conversion makes no folder" || bad "plain conversion makes no folder"
cp "$TMP/multipage-src.pdf" "$TMP/badpage.pdf"
OUT="$("$BIN" --to jpg "$TMP/badpage.pdf" --pages "99" 2>&1)"
contains "page past the end is named" "$OUT" "doesn’t exist"
contains "bad page file is still the PDF" "$(file -b "$TMP/badpage.pdf")" "PDF document"
cp "$TMP/multipage-src.pdf" "$TMP/clash.pdf"
mkdir -p "$TMP/clash"
OUT="$("$BIN" --to jpg "$TMP/clash.pdf" --pages "1-3" 2>&1)"
contains "taken folder name is refused" "$OUT" "already exists"
[[ ! -e "$TMP/clash/page-01.jpg" ]] && ok "clashing folder was left empty" || bad "clashing folder was left empty"
# The dialog's "keep the original" tick (--keep here): folder made, PDF stays beside it.
cp "$TMP/multipage-src.pdf" "$TMP/keeppage.pdf"
OUT="$("$BIN" --to jpg "$TMP/keeppage.pdf" --pages "1-2" --keep 2>&1)"
contains "keep tick conversion succeeds" "$OUT" "[SUCCESS]"
[[ -f "$TMP/keeppage/page-02.jpg" ]] && ok "keep tick still makes the folder" || bad "keep tick still makes the folder"
contains "keep tick leaves the original PDF beside the folder" "$(file -b "$TMP/keeppage.pdf" 2>/dev/null)" "PDF document"
# And without the tick (the specific-pages case above) the original is in the Trash, not beside the folder.
[[ ! -e "$TMP/clip.pdf" ]] && ok "unticked original goes to the Trash" || bad "unticked original goes to the Trash"
# Resolution: default 300 dpi, explicit 72/150, and every picture format accepted.
contains "PDF → picture defaults to 300 dpi" "$(magick identify -format '%wx%h' "$TMP/plain.jpg" 2>/dev/null)" "833x625"
cp "$TMP/multipage-src.pdf" "$TMP/dpi72.pdf"
OUT="$("$BIN" --to jpg "$TMP/dpi72.pdf" --pages "1" --dpi 72 2>&1)"
contains "72 dpi conversion succeeds" "$OUT" "[SUCCESS]"
contains "72 dpi gives 200x150 for a 200x150pt page" "$(magick identify -format '%wx%h' "$TMP/dpi72.jpg" 2>/dev/null)" "200x150"
contains "72 dpi is recorded in the row" "$OUT" "72 dpi"
cp "$TMP/multipage-src.pdf" "$TMP/dpi150.pdf"
"$BIN" --to png "$TMP/dpi150.pdf" --pages "2" --dpi 150 >/dev/null 2>&1
contains "150 dpi gives 417x313" "$(magick identify -format '%wx%h' "$TMP/dpi150.png" 2>/dev/null)" "417x313"
for PAIR in webp:WEBP tiff:TIFF gif:GIF bmp:BMP avif:AVIF heic:HEIC ico:ICO; do
    EXT="${PAIR%%:*}"
    cp "$TMP/multipage-src.pdf" "$TMP/fmt-$EXT.pdf"
    "$BIN" --to "$EXT" "$TMP/fmt-$EXT.pdf" --pages "2-3" --dpi 72 >/dev/null 2>&1
    if [[ -f "$TMP/fmt-$EXT/page-02.$EXT" && -f "$TMP/fmt-$EXT/page-03.$EXT" ]]; then
        ok "$EXT pages made with dpi choice"
    else
        bad "$EXT pages made with dpi choice"
    fi
done
cp "$TMP/multipage-src.pdf" "$TMP/baddpi.pdf"
OUT="$("$BIN" --to jpg "$TMP/baddpi.pdf" --dpi 5 2>&1)"
contains "out-of-range dpi is refused" "$OUT" "between 36 and 1200 dpi"
[[ -f "$TMP/baddpi.pdf" ]] && ok "bad dpi leaves the PDF untouched" || bad "bad dpi leaves the PDF untouched"
cp "$TMP/multipage-src.pdf" "$TMP/notimage.pdf"
OUT="$("$BIN" --to txt "$TMP/notimage.pdf" --pages "1" 2>&1)"
contains "page choice refused for a non-picture target" "$OUT" "Page choices work only"
# +keep in the name keeps the original even without the dialog's tick.
cp "$TMP/multipage-src.pdf" "$TMP/keepauto+keep.pdf"
OUT="$("$BIN" --to jpg "$TMP/keepauto+keep.pdf" --pages "1-2" 2>&1)"
contains "+keep name conversion succeeds" "$OUT" "[SUCCESS]"
[[ -f "$TMP/keepauto/page-02.jpg" && -f "$TMP/keepauto.pdf" ]] && ok "+keep keeps the original PDF beside the folder" || bad "+keep keeps the original PDF beside the folder"
# Documents (docx here) become pictures with page choice and resolution like PDFs.
for i in $(seq 1 160); do echo "Document page test paragraph. It repeats so the document prints on several pages when typeset by the macOS text engine."; done > "$TMP/longdoc.txt"
pandoc "$TMP/longdoc.txt" -o "$TMP/longdoc.docx" 2>/dev/null
cp "$TMP/longdoc.docx" "$TMP/longdoc.jpg"
OUT="$("$BIN" --dry-run "$TMP/longdoc.jpg" 2>&1)"
contains "multi-page document → picture now converts its first page" "$OUT" "exit code: 0"
cp "$TMP/longdoc.docx" "$TMP/docpages.docx"
OUT="$("$BIN" --to jpg "$TMP/docpages.docx" --pages "1-2" --dpi 72 2>&1)"
contains "document pages conversion succeeds" "$OUT" "[SUCCESS]"
[[ -d "$TMP/docpages" && -f "$TMP/docpages/page-01.jpg" && -f "$TMP/docpages/page-02.jpg" ]] && ok "document pages make a folder with two pictures" || bad "document pages make a folder with two pictures"
contains "document page picture is a real JPEG" "$(file -b "$TMP/docpages/page-02.jpg" 2>/dev/null)" "JPEG image data"
cp "$TMP/longdoc.docx" "$TMP/docbad.docx"
OUT="$("$BIN" --to jpg "$TMP/docbad.docx" --pages "999" 2>&1)"
contains "document page past the end names the real page count" "$OUT" "doesn’t exist — this document has"
# +privacy on a folder of pages: each page is cleaned, the folder itself is never scrubbed.
cp "$TMP/longdoc.docx" "$TMP/docpriv+privacy.docx"
OUT="$("$BIN" --to jpg "$TMP/docpriv+privacy.docx" --pages "1-2" --dpi 72 2>&1)"
contains "document pages with +privacy succeed" "$OUT" "[SUCCESS]"
[[ -f "$TMP/docpriv/page-01.jpg" && -f "$TMP/docpriv/page-02.jpg" ]] && ok "+privacy document pages were written" || bad "+privacy document pages were written"
cp "$TMP/multipage-src.pdf" "$TMP/privpdf+privacy.pdf"
OUT="$("$BIN" --to jpg "$TMP/privpdf+privacy.pdf" --pages "1-2" --dpi 72 2>&1)"
contains "PDF pages with +privacy succeed" "$OUT" "[SUCCESS]"
[[ -f "$TMP/privpdf/page-02.jpg" ]] && ok "+privacy PDF pages were written" || bad "+privacy PDF pages were written"
cp "$TMP/longdoc.docx" "$TMP/doc72.docx"
cp "$TMP/longdoc.docx" "$TMP/doc300.docx"
"$BIN" --to png "$TMP/doc72.docx" --dpi 72 >/dev/null 2>&1
"$BIN" --to png "$TMP/doc300.docx" --dpi 300 >/dev/null 2>&1
contains "document 72 dpi render is Letter size" "$(magick identify -format '%wx%h' "$TMP/doc72.png" 2>/dev/null)" "612x792"
contains "document 300 dpi render is crisp (2550x3300)" "$(magick identify -format '%wx%h' "$TMP/doc300.png" 2>/dev/null)" "2550x3300"
# The extension is never evidence: bytes the sniffer cannot identify must not be called
# "already matching" (found by the QA pass on 2026-12-01).
dd if=/dev/zero bs=64 count=1 2>/dev/null | tr '\000' '\001' > "$TMP/mystery.jpg"
OUT="$("$BIN" --convert "$TMP/mystery.jpg" 2>&1)"
contains "unidentifiable bytes named .jpg are refused, not skipped" "$OUT" "[FAILED]"
[[ -s "$TMP/mystery.jpg" ]] && ok "unidentifiable file left untouched" || bad "unidentifiable file was altered"
: > "$TMP/zero.txt"
contains "an empty file is reported as empty" "$("$BIN" --convert "$TMP/zero.txt" 2>&1)" "empty (0 bytes)"
# A download that happens to land in a watched folder is not a conversion request.
printf '{"a": 1}\n' > "$TMP/downloaded.json"
OUT="$("$BIN" --convert "$TMP/downloaded.json" 2>&1)"
contains "a downloaded .json is ignored, not reported as a failure" "$OUT" "No conversion needed"
[[ -f "$TMP/downloaded.json" ]] && ok "the .json download is left alone" || bad "the .json download was removed"
echo "▸ 12/25 New: scanned PDF, folder audit, resize modifiers..."
# A picture-only PDF has no text layer; Vision reads the rendered pages.
if [[ -n "${FONT:-}" ]]; then
    magick -size 900x300 xc:white -font "$FONT" -pointsize 64 -fill black \
        -gravity center -annotate +0+0 'SCANNED PAGE' "$TMP/san.png" 2>/dev/null
    magick "$TMP/san.png" "$TMP/scanpage.pdf" 2>/dev/null
    cp "$TMP/scanpage.pdf" "$TMP/scanpage.txt"
    OUT="$("$BIN" --convert "$TMP/scanpage.txt" 2>&1)"
    contains "scanned PDF to text uses OCR" "$OUT" "OCR"
    # The old check only looked for the word OCR, so a failure that mentioned the engine
    # passed while the file still held PDF bytes. Assert the conversion itself.
    contains "scanned PDF conversion succeeded" "$OUT" "[SUCCESS]"
    contains "scanned PDF text is extracted" "$(cat "$TMP/scanpage.txt" 2>/dev/null)" "SCANNED"
else
    skip "scanned PDF OCR (no usable font on this machine)"
fi
# Folder audit: bytes disagree with the extension.
magick -size 80x60 xc:teal "$TMP/audit-good.jpg" 2>/dev/null
cp "$TMP/audit-good.jpg" "$TMP/audit-wrong.png"
contains "folder audit finds a mislabelled file" "$("$BIN" --audit "$TMP" 2>&1)" "audit-wrong.png"
# Resize modifiers: longest side, and a percentage.
magick -size 2000x1500 xc:gray "$TMP/big.png" 2>/dev/null
cp "$TMP/big.png" "$TMP/big+1200px.jpg"
OUT="$("$BIN" --dry-run "$TMP/big+1200px.jpg" --keep 2>&1)"
PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
contains "resize +1200px gives 1200x900" "$(magick identify -format '%wx%h' "$PROBE" 2>/dev/null)" "1200x900"
rm -f "$PROBE"
cp "$TMP/big.png" "$TMP/half+50%.jpg"
OUT="$("$BIN" --dry-run "$TMP/half+50%.jpg" --keep 2>&1)"
PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
contains "resize +50% gives 1000x750" "$(magick identify -format '%wx%h' "$PROBE" 2>/dev/null)" "1000x750"
rm -f "$PROBE"
magick -size 400x300 xc:gray "$TMP/small.png" 2>/dev/null
cp "$TMP/small.png" "$TMP/small+1200px.jpg"
OUT="$("$BIN" --dry-run "$TMP/small+1200px.jpg" --keep 2>&1)"
PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
contains "resize +1200px never enlarges" "$(magick identify -format '%wx%h' "$PROBE" 2>/dev/null)" "400x300"
rm -f "$PROBE"
echo "▸ 13/25 Batch 1 formats..."
if command -v rsvg-convert >/dev/null 2>&1; then
    printf '%s' '<svg xmlns="http://www.w3.org/2000/svg" width="240" height="120"><rect width="240" height="120" fill="#1a73e8"/><text x="20" y="80" font-family="Helvetica" font-size="40" fill="#fff">RC</text></svg>' > "$TMP/logo.svg"
    cp "$TMP/logo.svg" "$TMP/logo.png"
    "$BIN" --convert "$TMP/logo.png" >/dev/null 2>&1
    contains "SVG becomes a real PNG" "$(file -b "$TMP/logo.png")" "PNG image data"
    contains "SVG keeps its intrinsic size" "$(magick identify -format '%wx%h' "$TMP/logo.png" 2>/dev/null)" "240x120"
else
    echo "  ... librsvg missing, skipping SVG"
fi
magick -size 1024x1024 xc:orange "$TMP/icon.png" 2>/dev/null
cp "$TMP/icon.png" "$TMP/favicon.ico"
"$BIN" --convert "$TMP/favicon.ico" >/dev/null 2>&1
contains "PNG to ICO is an icon resource" "$(file -b "$TMP/favicon.ico")" "icon resource"
contains "PNG to ICO is capped at 256 px" "$(magick identify -format '%w' "$TMP/favicon.ico" 2>/dev/null)" "256"
cp "$TMP/favicon.ico" "$TMP/fav.png"
"$BIN" --convert "$TMP/fav.png" >/dev/null 2>&1
contains "ICO renamed .png becomes a PNG" "$(file -b "$TMP/fav.png")" "PNG image data"
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=200x150:rate=10:duration=1" -c:v libx264 -pix_fmt yuv420p "$TMP/roundtrip.mp4"
    cp "$TMP/roundtrip.mp4" "$TMP/moving.gif"
    "$BIN" --convert "$TMP/moving.gif" >/dev/null 2>&1
    contains "video to GIF keeps the frames" "$(magick identify -format '%n' "$TMP/moving.gif" 2>/dev/null | head -1)" "10"
    cp "$TMP/moving.gif" "$TMP/back.mp4"
    "$BIN" --convert "$TMP/back.mp4" >/dev/null 2>&1
    contains "GIF to MP4 is H.264" "$(ffprobe -v error -select_streams v -show_entries stream=codec_name -of csv=p=0 "$TMP/back.mp4" 2>/dev/null)" "h264"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=1" "$TMP/tone.wav"
    cp "$TMP/tone.wav" "$TMP/take.aiff"
    "$BIN" --convert "$TMP/take.aiff" >/dev/null 2>&1
    contains "WAV to AIFF is real AIFF" "$(file -b "$TMP/take.aiff")" "AIFF audio"
    cp "$TMP/take.aiff" "$TMP/song.mp3"
    "$BIN" --convert "$TMP/song.mp3" >/dev/null 2>&1
    contains "AIFF to MP3 works" "$(file -b "$TMP/song.mp3")" "MPEG ADTS"
fi
magick -size 300x200 gradient:red-blue "$TMP/flat.png" 2>/dev/null
magick "$TMP/flat.png" "$TMP/design.psd" 2>/dev/null
cp "$TMP/design.psd" "$TMP/design-copy.png"
"$BIN" --convert "$TMP/design-copy.png" >/dev/null 2>&1
contains "PSD becomes a PNG" "$(file -b "$TMP/design-copy.png")" "PNG image data"
echo "▸ 14/25 Audio modifiers..."
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=2" -b:a 128k "$TMP/base128.mp3"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=2" "$TMP/basecd.wav"
    rate() { ffprobe -v error -select_streams a:0 -show_entries stream=bit_rate -of csv=p=0 "$1" 2>/dev/null; }
    # Upscaling must be refused, not faked.
    cp "$TMP/base128.mp3" "$TMP/loud+256kbps.mp3"
    contains "audio upscale is refused" "$("$BIN" --dry-run "$TMP/loud+256kbps.mp3" 2>&1)" "cannot add quality"
    # A lower bitrate is honoured.
    cp "$TMP/base128.mp3" "$TMP/small+96kbps.mp3"
    OUT="$("$BIN" --dry-run "$TMP/small+96kbps.mp3" --keep 2>&1)"
    PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
    contains "+96kbps produces a 96 kbps file" "$(rate "$PROBE")" "96000"
    rm -f "$PROBE"
    # +min is one rung down from the source: 128 kbps becomes 64 kbps.
    cp "$TMP/base128.mp3" "$TMP/tiny+min.mp3"
    OUT="$("$BIN" --dry-run "$TMP/tiny+min.mp3" --keep 2>&1)"
    PROBE="$(sed -n 's/^probe file: //p' <<< "$OUT")"
    contains "+min steps 128 kbps audio down to 64" "$(rate "$PROBE")" "64000"
    rm -f "$PROBE"
    # Lossless targets cannot take a bitrate.
    cp "$TMP/basecd.wav" "$TMP/cd+128kbps.wav"
    contains "lossless targets explain themselves" "$("$BIN" --dry-run "$TMP/cd+128kbps.wav" 2>&1)" "lossless format"
fi
echo "▸ 15/25 Batch 2 formats..."
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=160x120:rate=10:duration=1" -c:v libx264 -pix_fmt yuv420p "$TMP/clip.flv" 2>/dev/null
    cp "$TMP/clip.flv" "$TMP/fromflv.mp4"
    "$BIN" --convert "$TMP/fromflv.mp4" >/dev/null 2>&1
    contains "FLV becomes MP4" "$(file -b "$TMP/fromflv.mp4")" "MP4"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=160x120:rate=10:duration=1" -c:v libx264 -pix_fmt yuv420p -f mpegts "$TMP/clip.ts" 2>/dev/null
    cp "$TMP/clip.ts" "$TMP/fromts.mp4"
    "$BIN" --convert "$TMP/fromts.mp4" >/dev/null 2>&1
    contains "TS becomes MP4" "$(file -b "$TMP/fromts.mp4")" "MP4"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=160x120:rate=10:duration=1" -c:v wmv2 -f asf "$TMP/clip.wmv" 2>/dev/null
    cp "$TMP/clip.wmv" "$TMP/fromwmv.mp4"
    "$BIN" --convert "$TMP/fromwmv.mp4" >/dev/null 2>&1
    contains "WMV becomes MP4" "$(file -b "$TMP/fromwmv.mp4")" "MP4"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=1" -c:a libopus "$TMP/take.opus" 2>/dev/null
    cp "$TMP/take.opus" "$TMP/fromopus.mp3"
    "$BIN" --convert "$TMP/fromopus.mp3" >/dev/null 2>&1
    contains "OPUS becomes MP3" "$(file -b "$TMP/fromopus.mp3")" "MPEG ADTS"
    cp "$TMP/fromopus.mp3" "$TMP/toopus.opus"
    "$BIN" --convert "$TMP/toopus.opus" >/dev/null 2>&1
    contains "MP3 becomes OPUS" "$(file -b "$TMP/toopus.opus")" "Opus audio"
fi
# Legacy Word through macOS textutil.
printf 'Legacy Word test.\n' > "$TMP/legacy.txt"
textutil -convert doc "$TMP/legacy.txt" -output "$TMP/legacy.doc" 2>/dev/null
cp "$TMP/legacy.doc" "$TMP/legacy.docx"
"$BIN" --convert "$TMP/legacy.docx" >/dev/null 2>&1
contains "DOC becomes DOCX" "$(file -b "$TMP/legacy.docx")" "Microsoft Word 2007+"
cp "$TMP/legacy.doc" "$TMP/legacy.pdf"
"$BIN" --convert "$TMP/legacy.pdf" >/dev/null 2>&1
contains "DOC becomes PDF" "$(file -b "$TMP/legacy.pdf")" "PDF document"
# Document targets that pandoc writes, and a notebook as a source.
printf '# Title\n\nSome text.\n' > "$TMP/plain.md"
cp "$TMP/plain.md" "$TMP/plain.rst"; "$BIN" --convert "$TMP/plain.rst" >/dev/null 2>&1
contains "Markdown becomes RST" "$(head -1 "$TMP/plain.rst" 2>/dev/null)" "Title"
cp "$TMP/plain.md" "$TMP/plain.org"; "$BIN" --convert "$TMP/plain.org" >/dev/null 2>&1
contains "Markdown becomes Org" "$(head -2 "$TMP/plain.org" 2>/dev/null | tr '\n' ' ')" "Title"
cp "$TMP/plain.md" "$TMP/plain.ipynb"; "$BIN" --convert "$TMP/plain.ipynb" >/dev/null 2>&1
contains "Markdown becomes a notebook" "$(file -b "$TMP/plain.ipynb")" "JSON"
# A picture embedded in a notebook: nbformat lands past the first kilobyte, so validation
# reads the file tail — on a <256 KB notebook that seek underflowed and crashed the process
# (found by the pairing matrix, avif -> ipynb, 2026-12-10).
cp "$TMP/base.png" "$TMP/picembed.ipynb"
contains "a picture becomes a small notebook without crashing" "$("$BIN" --convert "$TMP/picembed.ipynb" 2>&1)" "[SUCCESS]"
contains "the small notebook is JSON" "$(file -b "$TMP/picembed.ipynb" 2>/dev/null)" "JSON"
printf '%s' '{"cells":[{"cell_type":"markdown","metadata":{},"source":["# From notebook\n"]}],"metadata":{},"nbformat":4,"nbformat_minor":5}' > "$TMP/nb.md"
cp "$TMP/nb.md" "$TMP/notebook.md"
"$BIN" --convert "$TMP/notebook.md" >/dev/null 2>&1
contains "Notebook becomes Markdown" "$(head -3 "$TMP/notebook.md" 2>/dev/null)" "From notebook"
# Office files are refused in plain language, never silently mislabelled.
mkdir -p "$TMP/xlsx/xl" "$TMP/pptx/ppt"
printf '<Types/>' > "$TMP/xlsx/[Content_Types].xml"; printf '<workbook/>' > "$TMP/xlsx/xl/workbook.xml"
printf '<Types/>' > "$TMP/pptx/[Content_Types].xml"; printf '<presentation/>' > "$TMP/pptx/ppt/presentation.xml"
(cd "$TMP/xlsx" && zip -qr "$TMP/book.xlsx" .)
(cd "$TMP/pptx" && zip -qr "$TMP/deck.pptx" .)
cp "$TMP/book.xlsx" "$TMP/sheet.pdf"
contains "an Excel workbook is refused with a plain message" "$("$BIN" --convert "$TMP/sheet.pdf" 2>&1)" "Excel workbook"
cp "$TMP/deck.pptx" "$TMP/slides.pdf"
contains "a PowerPoint deck is refused with a plain message" "$("$BIN" --convert "$TMP/slides.pdf" 2>&1)" "PowerPoint deck"
cp "$TMP/book.xlsx" "$TMP/sheet.docx"
"$BIN" --convert "$TMP/sheet.docx" >/dev/null 2>&1
contains "a workbook renamed .docx is left as a workbook" "$(file -b "$TMP/sheet.docx")" "Microsoft Excel 2007+"
pandoc "$TMP/plain.md" -o "$TMP/book.epub" 2>/dev/null
cp "$TMP/book.epub" "$TMP/novel.docx"
"$BIN" --convert "$TMP/novel.docx" >/dev/null 2>&1
contains "an EPUB renamed .docx really becomes Word" "$(file -b "$TMP/novel.docx")" "Microsoft Word 2007+"
echo "▸ 16/25 Edge cases (names, damaged files, permissions)..."
magick -size 200x150 xc:'#2b6cb0' "$TMP/src.png" 2>/dev/null
for name in "my photo (1)" "café ☕" "हिंदी नाम" "ગુજરાતી નામ"; do
    cp "$TMP/src.png" "$TMP/$name.jpg"
    "$BIN" --convert "$TMP/$name.jpg" >/dev/null 2>&1
    contains "name accepted: $name" "$(file -b "$TMP/$name.jpg" 2>/dev/null)" "JPEG image data"
done
: > "$TMP/empty.jpg"
contains "0-byte file is refused" "$("$BIN" --convert "$TMP/empty.jpg" 2>&1)" "empty (0 bytes)"
head -c 120 "$TMP/src.png" > "$TMP/broken.jpg"
BEFORE="$(shasum "$TMP/broken.jpg" | cut -d' ' -f1)"
"$BIN" --convert "$TMP/broken.jpg" >/dev/null 2>&1
contains "truncated file is left byte-for-byte alone" "$(shasum "$TMP/broken.jpg" | cut -d' ' -f1)" "$BEFORE"
mkdir -p "$TMP/ro"; cp "$TMP/src.png" "$TMP/ro/frozen.jpg"; SIZE="$(stat -f%z "$TMP/ro/frozen.jpg")"
chmod 555 "$TMP/ro"
contains "read-only folder fails cleanly" "$("$BIN" --convert "$TMP/ro/frozen.jpg" 2>&1)" "FAILED"
contains "file in a read-only folder is intact" "$(stat -f%z "$TMP/ro/frozen.jpg")" "$SIZE"
chmod 755 "$TMP/ro"
contains "missing path errors" "$("$BIN" --convert "$TMP/nowhere.jpg" 2>&1)" "File not found"
VOL=0
for i in $(seq -w 1 50); do
    cp "$TMP/src.png" "$TMP/vol$i+keep.jpg"
    "$BIN" --convert "$TMP/vol$i+keep.jpg" >/dev/null 2>&1 || continue
    file -b "$TMP/vol$i.jpg" 2>/dev/null | grep -q JPEG && VOL=$((VOL + 1))
done
contains "50 files convert in a batch" "$VOL" "50"

echo "▸ 17/25 Format matrix (every writable target)..."
magick -size 240x180 gradient:red-blue "$TMP/m-src.png" 2>/dev/null
for tgt in jpg webp tiff gif bmp avif ico; do
    cp "$TMP/m-src.png" "$TMP/m.$tgt"
    "$BIN" --convert "$TMP/m.$tgt" >/dev/null 2>&1
    case "$tgt" in
        jpg)  want="JPEG image data" ;;
        webp) want="Web/P image" ;;
        tiff) want="TIFF image data" ;;
        gif)  want="GIF image data" ;;
        bmp)  want="bitmap" ;;
        avif) want="AVIF" ;;
        ico)  want="icon resource" ;;
    esac
    contains "picture target .$tgt" "$(file -b "$TMP/m.$tgt" 2>/dev/null)" "$want"
done
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=1" "$TMP/m-src.wav"
    for tgt in mp3 m4a aac flac ogg opus aiff; do
        cp "$TMP/m-src.wav" "$TMP/m.$tgt"
        "$BIN" --convert "$TMP/m.$tgt" >/dev/null 2>&1
        case "$tgt" in
            mp3) codec="mp3" ;;
            m4a|aac) codec="aac" ;;
            flac) codec="flac" ;;
            ogg|opus) codec="opus" ;;
            aiff) codec="pcm_s16be" ;;
        esac
        contains "audio target .$tgt" "$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$TMP/m.$tgt" 2>/dev/null)" "$codec"
    done
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=160x120:rate=10:duration=1" -c:v libx264 -pix_fmt yuv420p "$TMP/m-src.mp4"
    for tgt in mov m4v mkv webm avi; do
        cp "$TMP/m-src.mp4" "$TMP/m.$tgt"
        "$BIN" --convert "$TMP/m.$tgt" >/dev/null 2>&1
        if [[ "$tgt" == "webm" ]]; then want="vp9"; else want="h264"; fi
        contains "video target .$tgt" "$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of csv=p=0 "$TMP/m.$tgt" 2>/dev/null)" "$want"
    done
fi
printf '# Matrix\n\nSome text.\n' > "$TMP/m-src.md"
for tgt in txt docx odt rtf html epub pdf; do
    cp "$TMP/m-src.md" "$TMP/m.$tgt"
    "$BIN" --convert "$TMP/m.$tgt" >/dev/null 2>&1
    case "$tgt" in
        docx) want="Microsoft Word 2007+" ;;
        odt)  want="OpenDocument Text" ;;
        rtf)  want="Rich Text Format" ;;
        html) want="HTML document" ;;
        epub) want="EPUB" ;;
        pdf)  want="PDF document" ;;
        *)    want="text" ;;
    esac
    contains "document target .$tgt" "$(file -b "$TMP/m.$tgt" 2>/dev/null)" "$want"
done

# A size in the name is a promise, not a setting.
magick -size 900x700 plasma:fractal "$TMP/noisy.png" 2>/dev/null
cp "$TMP/noisy.png" "$TMP/fit+40kb.jpg"
"$BIN" --convert "$TMP/fit+40kb.jpg" >/dev/null 2>&1
FITSIZE="$(stat -f%z "$TMP/fit.jpg" 2>/dev/null || echo 99999999)"
check "image +40kb lands under 40 KB ($FITSIZE bytes)" "[[ $FITSIZE -gt 0 && $FITSIZE -le 40000 ]]"
contains "the size promise keeps a real JPEG" "$(file -b "$TMP/fit.jpg" 2>/dev/null)" "JPEG image data"
contains "free space is reported" "$("$BIN" --space "$TMP" 2>&1)" "free:"

echo "▸ 18/25 Release packaging and timing..."
BUNDLE="build/RenameConvert.app"
VERSION_IN_SCRIPT="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' build_app.sh | head -1)"
contains "bundle version matches build_app.sh" "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "$VERSION_IN_SCRIPT"
contains "bundle identifier present" "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "com.param.renameconvert"
contains "principal class is NSApplication" "$(/usr/libexec/PlistBuddy -c 'Print NSPrincipalClass' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "NSApplication"
contains "bundle declares the Convert Finder service" "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:0:NSMessage' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "renameConvertService"
contains "bundle declares the Transcribe Finder service" "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:1:NSMessage' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "renameConvertTranscribe"
contains "services name their port (Finder hides them without it)" "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:0:NSPortName' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "RenameConvert"
contains "Convert service matches any file" "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:0:NSSendFileTypes:0' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "public.item"
contains "Transcribe service matches audio" "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:1:NSSendFileTypes:0' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "public.audio"
contains "service titles carry the app name" "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:0:NSMenuItem:default' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "RenameConvert"
check "Finder Sync extension is bundled" "[[ -x build/RenameConvert.app/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/MacOS/RenameConvertFinderSync ]]"
contains "extension point is Finder Sync" "$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' "$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/Info.plist" 2>/dev/null)" "com.apple.FinderSync"
check "extension declares NSExtensionAttributes (pluginkit rejects appexes without it)" "[[ -n \$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionAttributes' "$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/Info.plist" 2>/dev/null) ]]"
contains "extension declares MacOSX support (pluginkit filters extensions without it)" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleSupportedPlatforms:0' "$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/Info.plist" 2>/dev/null)" "MacOSX"
check "extension enters through _NSExtensionMain (a plain main exits before pluginkit can use it)" "nm '$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/MacOS/RenameConvertFinderSync' 2>/dev/null | grep -q 'U _NSExtensionMain'"
check "extension is sandboxed (pluginkit hides unsandboxed appexes here)" "codesign -d --entitlements - '$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex' 2>/dev/null | grep -A2 'com.apple.security.app-sandbox' | grep -q true"
check "extension groups items in a submenu (Finder flattens a bare returned menu)" "strings '$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/MacOS/RenameConvertFinderSync' 2>/dev/null | grep -q 'setSubmenu:'"
check "extension sets no Finder badge (blue watched dot removed, 2026-12-13)" "! strings '$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/MacOS/RenameConvertFinderSync' 2>/dev/null | grep -q 'setBadgeImage:'"
contains "extension has its own display name (Activity Monitor distinguishes it from the app)" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$BUNDLE/Contents/PlugIns/RenameConvertFinderSync.appex/Contents/Info.plist" 2>/dev/null)" "RenameConvert Finder Extension"
contains "main app registers the renameconvert URL scheme" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLSchemes:0' "$BUNDLE/Contents/Info.plist" 2>/dev/null)" "renameconvert"
check "ad-hoc signature verifies" "codesign --verify --deep --strict '$BUNDLE' >/dev/null 2>&1"
contains "bundled binary runs" "$("$BUNDLE/Contents/MacOS/RenameConvert" --tools 2>&1 | head -1)" "magick="
# The disk image is the thing people download; build it and inspect the result.
DMG="build/RenameConvert-${VERSION_IN_SCRIPT}.dmg"
if ./Scripts/make_dmg.sh > "$TMP/dmg.log" 2>&1; then
    ok "the disk image builds and mounts"
else
    bad "the disk image builds and mounts"
    tail -5 "$TMP/dmg.log" | sed 's/^/      /'
fi
check "the disk image exists ($(du -h "$DMG" 2>/dev/null | cut -f1 | tr -d ' '))" "[[ -s '$DMG' ]]"
contains "the disk image is compressed" "$(hdiutil imageinfo "$DMG" 2>/dev/null | grep -c 'UDZO')" "1"
contains "the disk image is not left mounted" "$(hdiutil info | grep -c "RenameConvert ${VERSION_IN_SCRIPT}")" "0"
# Demo files: generated on the spot, and the bytes must be what the names claim.
DEMO_DIR="$TMP/demos"
if ./Scripts/make_demo_files.sh "$DEMO_DIR" >"$TMP/demos.log" 2>&1; then
    ok "demo files generate"
else
    bad "demo files generate"
    tail -5 "$TMP/demos.log" | sed 's/^/      /'
fi
contains "demo photo is really HEIC" "$(file -b "$DEMO_DIR/holiday.heic" 2>/dev/null)" "HEIF"
contains "demo scan is a PNG" "$(file -b "$DEMO_DIR/invoice-scan.png" 2>/dev/null)" "PNG image"
contains "demo clip is a QuickTime movie" "$(file -b "$DEMO_DIR/clip.mov" 2>/dev/null)" "QuickTime"
contains "demo song is WAVE audio" "$(file -b "$DEMO_DIR/song.wav" 2>/dev/null)" "WAVE audio"
contains "demo voice memo is M4A audio" "$(file -b "$DEMO_DIR/voice-note.m4a" 2>/dev/null)" "M4A"
check "demo note exists" "[[ -s '$DEMO_DIR/notes.md' ]]"
magick -size 800x600 gradient:red-blue "$TMP/timed.png" 2>/dev/null
cp "$TMP/timed.png" "$TMP/timed.jpg"
START="$(python3 -c 'import time;print(time.time())')"
"$BIN" --convert "$TMP/timed.jpg" >/dev/null 2>&1
ELAPSED="$(python3 -c "import time;print(round(time.time()-$START, 2))")"
FAST="$(awk -v e="$ELAPSED" 'BEGIN{print (e < 3) ? "yes" : "no"}')"
contains "image conversion under 3 s (${ELAPSED}s)" "$FAST" "yes"
echo "▸ 19/25 Privacy modifier (+privacy)..."
# A generated camera photo with GPS, make, model, dates and exposure settings.
PRIVACY_FIXTURE="$GPS_FIXTURE"
if [[ -f "$PRIVACY_FIXTURE" ]]; then
    cp "$PRIVACY_FIXTURE" "$TMP/street+privacy.jpg"
    OUT="$("$BIN" --convert "$TMP/street+privacy.jpg" 2>&1)"
    contains "privacy: conversion succeeded" "$OUT" "[SUCCESS]"
    META="$(magick identify -verbose "$TMP/street.jpg" 2>/dev/null)"
    contains "privacy: GPS is gone" "$(printf '%s' "$META" | grep -c 'exif:GPS')" "0"
    contains "privacy: camera make is gone" "$(printf '%s' "$META" | grep -c 'exif:Make')" "0"
    contains "privacy: camera model is gone" "$(printf '%s' "$META" | grep -c 'exif:Model')" "0"
    contains "privacy: date taken is gone" "$(printf '%s' "$META" | grep -c 'exif:DateTimeOriginal')" "0"
    contains "privacy: exposure is kept" "$(printf '%s' "$META" | grep -c 'exif:ExposureTime')" "1"
    contains "privacy: aperture is kept" "$(printf '%s' "$META" | grep -c 'exif:FNumber')" "1"
    SAME_SIZE="$([[ "$(magick identify -format '%wx%h' "$TMP/street.jpg" 2>/dev/null)" == "$(magick identify -format '%wx%h' "$HOME/.Trash/street-original.jpg" 2>/dev/null)" ]] && echo yes || echo no)"
    contains "privacy: the picture keeps its size" "$SAME_SIZE" "yes"

    # PNG keeps no camera settings through this pipeline; the pixels must be untouched.
    cp "$PRIVACY_FIXTURE" "$TMP/map+privacy.png"
    OUT="$("$BIN" --convert "$TMP/map+privacy.png" 2>&1)"
    contains "privacy: PNG conversion succeeded" "$OUT" "[SUCCESS]"
    META="$(magick identify -verbose "$TMP/map.png" 2>/dev/null)"
    contains "privacy: PNG keeps no GPS" "$(printf '%s' "$META" | grep -c 'exif:GPS')" "0"
    contains "privacy: PNG keeps no camera details" "$(printf '%s' "$META" | grep -c 'exif:Make')" "0"
    cp "$PRIVACY_FIXTURE" "$TMP/map-ref.png"
    "$BIN" --convert "$TMP/map-ref.png" >/dev/null 2>&1
    contains "privacy: PNG pixels are untouched" "$(magick compare -metric AE "$TMP/map-ref.png" "$TMP/map.png" null: 2>&1)" "0"

    # WebP, AVIF and GIF have no ImageIO rewrite, so their metadata containers are emptied in
    # place instead. Each is a real format carrying real metadata, so each result is inspected.
    cp "$PRIVACY_FIXTURE" "$TMP/map+privacy.webp"
    contains "privacy: a WebP is cleaned" "$("$BIN" --convert "$TMP/map+privacy.webp" 2>&1)" "[SUCCESS]"
    contains "privacy: the WebP keeps no GPS" "$(magick identify -verbose "$TMP/map.webp" 2>/dev/null | grep -c 'exif:GPS')" "0"
    contains "privacy: the WebP EXIF chunk is gone" "$(python3 -c "d=open('$TMP/map.webp','rb').read(); print(1 if b'EXIF' not in d and b'NIKON' not in d else 0)")" "1"
    contains "privacy: the WebP still decodes" "$(magick identify -format '%m' "$TMP/map.webp" 2>/dev/null)" "WEBP"
    cp "$PRIVACY_FIXTURE" "$TMP/plain.webp"; "$BIN" --convert "$TMP/plain.webp" >/dev/null 2>&1
    contains "privacy: the WebP pixels are untouched" "$(magick compare -metric AE "$TMP/plain.webp" "$TMP/map.webp" null: 2>&1)" "0"

    cp "$PRIVACY_FIXTURE" "$TMP/map+privacy.avif"
    contains "privacy: an AVIF is cleaned" "$("$BIN" --convert "$TMP/map+privacy.avif" 2>&1)" "[SUCCESS]"
    contains "privacy: the AVIF keeps no GPS" "$(magick identify -verbose "$TMP/map.avif" 2>/dev/null | grep -c 'exif:GPS')" "0"
    contains "privacy: the AVIF reports no EXIF profile" "$(magick identify -verbose "$TMP/map.avif" 2>/dev/null | grep -ci 'profile-exif')" "0"
    contains "privacy: the AVIF still decodes" "$(magick identify -format '%m' "$TMP/map.avif" 2>/dev/null)" "AVIF"
    contains "privacy: no camera text is left in the AVIF" "$(python3 -c "d=open('$TMP/map.avif','rb').read(); print(1 if b'NIKON' not in d and b'GPS' not in d and b'COOLPIX' not in d else 0)")" "1"

    cp "$PRIVACY_FIXTURE" "$TMP/map+privacy.gif"
    contains "privacy: a GIF is cleaned" "$("$BIN" --convert "$TMP/map+privacy.gif" 2>&1)" "[SUCCESS]"
    contains "privacy: the GIF still decodes" "$(magick identify -format '%m' "$TMP/map.gif" 2>/dev/null)" "GIF"

    # BMP and ICO have nowhere to keep EXIF at all, so they are checked rather than rewritten.
    cp "$PRIVACY_FIXTURE" "$TMP/map+privacy.bmp"
    contains "privacy: a BMP is accepted" "$("$BIN" --convert "$TMP/map+privacy.bmp" 2>&1)" "[SUCCESS]"
    contains "privacy: the BMP carries no camera text" "$(python3 -c "d=open('$TMP/map.bmp','rb').read(); print(1 if b'NIKON' not in d and b'Exif' not in d and b'GPS' not in d else 0)")" "1"
    cp "$PRIVACY_FIXTURE" "$TMP/map+privacy.ico"
    contains "privacy: an ICO is accepted" "$("$BIN" --convert "$TMP/map+privacy.ico" 2>&1)" "[SUCCESS]"
    contains "privacy: the ICO carries no camera text" "$(python3 -c "d=open('$TMP/map.ico','rb').read(); print(1 if b'NIKON' not in d and b'Exif' not in d and b'GPS' not in d else 0)")" "1"
    contains "privacy: the ICO still decodes" "$(magick identify -format '%m' "$TMP/map.ico" 2>/dev/null)" "ICO"

    # A photo saved as a document embeds the picture inside it. The document scrubber removes
    # that picture's GPS too, so these now succeed — and must really be clean.
    if command -v pdfimages >/dev/null 2>&1; then
        cp "$PRIVACY_FIXTURE" "$TMP/embed+privacy.pdf"
        contains "privacy: a photo becomes a PDF" "$("$BIN" --convert "$TMP/embed+privacy.pdf" 2>&1)" "[SUCCESS]"
        mkdir -p "$TMP/pdfimgs"
        pdfimages -all "$TMP/embed.pdf" "$TMP/pdfimgs/i" >/dev/null 2>&1
        contains "privacy: the PDF's embedded picture keeps no GPS" "$(for f in "$TMP/pdfimgs"/*; do magick identify -verbose "$f" 2>/dev/null | grep -c 'exif:GPS'; done | paste -sd+ - | bc)" "0"
    else
        skip "privacy: embedded picture in a PDF (pdfimages is missing)"
    fi
    cp "$PRIVACY_FIXTURE" "$TMP/embed+privacy.docx"
    contains "privacy: a photo becomes Word" "$("$BIN" --convert "$TMP/embed+privacy.docx" 2>&1)" "[SUCCESS]"
    unzip -o -q "$TMP/embed.docx" -d "$TMP/docxcheck" 2>/dev/null
    contains "privacy: the Word file's embedded picture keeps no GPS" "$(for f in "$TMP/docxcheck"/word/media/*; do magick identify -verbose "$f" 2>/dev/null | grep -c 'exif:GPS'; done | paste -sd+ - | bc)" "0"

    # The reverse: a PDF page becoming a picture. The rendered picture is cleaned on the way out.
    magick -size 200x150 xc:white "$TMP/page.png" 2>/dev/null
    magick "$TMP/page.png" "$TMP/page.pdf" 2>/dev/null
    cp "$TMP/page.pdf" "$TMP/page+privacy.jpg"
    contains "privacy: a PDF page becomes a picture" "$("$BIN" --convert "$TMP/page+privacy.jpg" 2>&1)" "[SUCCESS]"
    contains "privacy: the rendered picture keeps no GPS" "$(magick identify -verbose "$TMP/page.jpg" 2>/dev/null | grep -c 'exif:GPS')" "0"

    cp "$PRIVACY_FIXTURE" "$TMP/alias+privacy.heif"
    contains "privacy: .heif is refused before any work" "$("$BIN" --convert "$TMP/alias+privacy.heif" 2>&1)" "cannot keep a cleaned picture"
    check "privacy: the refused .heif is not written" "[[ ! -e '$TMP/alias.heif' ]]"

    # Pictures with nothing to remove still convert.
    magick -size 40x30 xc:white "$TMP/blank.png" 2>/dev/null
    cp "$TMP/blank.png" "$TMP/blank+privacy.jpg"
    contains "privacy: a clean picture still converts" "$("$BIN" --convert "$TMP/blank+privacy.jpg" 2>&1)" "[SUCCESS]"

    # `min` already strips everything, so the two together must simply work.
    cp "$PRIVACY_FIXTURE" "$TMP/both+privacy+min.jpg"
    contains "privacy: works alongside +min" "$("$BIN" --convert "$TMP/both+privacy+min.jpg" 2>&1)" "[SUCCESS]"
else
    bad "privacy modifier (the generated GPS fixture is missing)"
fi

echo "▸ 20/25 Folder conversion (a folder renamed with +modifiers)..."
FOLDER_ROOT="$TMP/folders"
mkdir -p "$FOLDER_ROOT/holiday+1200px"
magick -size 2400x1800 xc:skyblue "$FOLDER_ROOT/holiday+1200px/beach.jpg" 2>/dev/null
magick -size 2000x1000 xc:seagreen "$FOLDER_ROOT/holiday+1200px/hills.png" 2>/dev/null
printf 'not a picture\n' > "$FOLDER_ROOT/holiday+1200px/notes.txt"
magick -size 900x900 xc:salmon "$FOLDER_ROOT/holiday+1200px/portrait+min.jpg" 2>/dev/null
OUT="$("$BIN" --folder "$FOLDER_ROOT/holiday+1200px" 2>&1)"
contains "folder: the batch reports its summary" "$OUT" "2 converted, 0 failed, 2 skipped"
contains "folder: the modifier is consumed" "$OUT" "renamed: holiday"
contains "folder: the first picture is resized" "$(magick identify -format '%wx%h' "$FOLDER_ROOT/holiday/beach.jpg" 2>/dev/null)" "1200x900"
contains "folder: the second picture is resized" "$(magick identify -format '%wx%h' "$FOLDER_ROOT/holiday/hills.png" 2>/dev/null)" "1200x600"
check "folder: a text file is left alone" "[[ -f '$FOLDER_ROOT/holiday/notes.txt' ]]"
check "folder: a file that already has modifiers is left alone" "[[ -f '$FOLDER_ROOT/holiday/portrait+min.jpg' ]]"
check "folder: the originals are in the Trash" "[[ -f '$HOME/.Trash/beach-original.jpg' && -f '$HOME/.Trash/hills-original.png' ]]"

# A clean name that is already taken: convert anyway, keep the modifier in the name.
mkdir -p "$FOLDER_ROOT/taken+1200px" "$FOLDER_ROOT/taken"
magick -size 1500x1000 xc:khaki "$FOLDER_ROOT/taken+1200px/one.jpg" 2>/dev/null
OUT="$("$BIN" --folder "$FOLDER_ROOT/taken+1200px" 2>&1)"
contains "folder: a name clash does not stop the batch" "$OUT" "1 converted"
check "folder: the name clash keeps the folder name" "[[ -d '$FOLDER_ROOT/taken+1200px' ]]"

# Spaces are ordinary characters.
mkdir -p "$FOLDER_ROOT/my photos+50%"
magick -size 400x200 xc:plum "$FOLDER_ROOT/my photos+50%/a.jpg" 2>/dev/null
"$BIN" --folder "$FOLDER_ROOT/my photos+50%" >/dev/null 2>&1
contains "folder: a name with spaces works" "$(magick identify -format '%wx%h' "$FOLDER_ROOT/my photos/a.jpg" 2>/dev/null)" "200x100"

# Privacy over a batch, on the real GPS photo.
mkdir -p "$FOLDER_ROOT/trip+privacy"
cp "$PRIVACY_FIXTURE" "$FOLDER_ROOT/trip+privacy/street.jpg"
"$BIN" --folder "$FOLDER_ROOT/trip+privacy" >/dev/null 2>&1
contains "folder: privacy cleans every picture" "$(magick identify -verbose "$FOLDER_ROOT/trip/street.jpg" 2>/dev/null | grep -c 'exif:GPS')" "0"

# No modifiers in the name: say how to use it instead of guessing.
mkdir -p "$FOLDER_ROOT/plain"
contains "folder: a plain folder is explained" "$("$BIN" --folder "$FOLDER_ROOT/plain" 2>&1)" "carries no picture modifiers"

# The cap keeps a huge folder from running all afternoon.
mkdir -p "$FOLDER_ROOT/many+80"
for i in $(seq 1 102); do magick -size 8x8 xc:gray "$FOLDER_ROOT/many+80/f$i.png" 2>/dev/null; done
FULL="$("$BIN" --folder "$FOLDER_ROOT/many+80" 2>&1)"
contains "folder: the batch stops at 100 files" "$(printf '%s' "$FULL" | grep '^summary:')" "100 converted"
contains "folder: the leftovers are counted" "$(printf '%s' "$FULL" | grep '^note:')" "2 more file(s) were left alone"

echo "▸ 21/25 Modifier mistakes and shortcuts..."
# A video height on a still picture: refused, with the picture modifier named.
cp "$PRIVACY_FIXTURE" "$TMP/heights+1080p.jpg"
OUT="$("$BIN" --convert "$TMP/heights+1080p.jpg" 2>&1)"
contains "modifier: a video height on a picture is refused" "$OUT" "is a video height"
contains "modifier: the picture alternative is named" "$OUT" "+1200px"
check "modifier: the refused picture is not written" "[[ ! -e '$TMP/heights.jpg' ]]"

# A typo is named, and the intended modifier is suggested.
cp "$PRIVACY_FIXTURE" "$TMP/typo+privacyy.jpg"
OUT="$("$BIN" --convert "$TMP/typo+privacyy.jpg" 2>&1)"
contains "modifier: a typo is refused" "$OUT" "not a modifier I know"
contains "modifier: the typo suggests the real one" "$OUT" "Did you mean +privacy"
check "modifier: the typo writes nothing" "[[ ! -e '$TMP/typo.jpg' ]]"

# Picture modifiers on audio and video are refused instead of silently ignored.
cp "$TMP/typo+privacyy.jpg" "$TMP/muted+mute.jpg" 2>/dev/null || cp "$PRIVACY_FIXTURE" "$TMP/muted+mute.jpg"
contains "modifier: +mute on a picture is refused" "$("$BIN" --convert "$TMP/muted+mute.jpg" 2>&1)" "a picture has no sound"
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -f lavfi -i "testsrc=size=160x120:duration=1" -c:v libx264 -pix_fmt yuv420p "$TMP/tiny.mp4" -loglevel error -y >/dev/null 2>&1
    cp "$TMP/tiny.mp4" "$TMP/size+1200px.mp4"
    contains "modifier: a picture size on a video is refused" "$("$BIN" --convert "$TMP/size+1200px.mp4" 2>&1)" "For a video, use +720p"
else
    skip "modifier: picture size on a video (ffmpeg is missing)"
fi

# +ocr on a picture must produce text, not silently do nothing.
cp "$PRIVACY_FIXTURE" "$TMP/read+ocr.jpg"
contains "modifier: +ocr explains its text target" "$("$BIN" --convert "$TMP/read+ocr.jpg" 2>&1)" "Rename it to read+ocr.txt"

# A shortcut expands before the rules run: resize and privacy together.
#
# The suite must never read the user's own saved shortcuts: they may have renamed or
# deleted one in Settings → Formats, and then the built-in list is (correctly) not in
# use. `--presets defaults` is the deterministic built-in list, and
# RENAMECONVERT_PRESETS points the app at a specific list for the test.
DEFAULTS="$("$BIN" --presets defaults 2>&1)"
cp "$PRIVACY_FIXTURE" "$TMP/short+web-ready.jpg"
OUT="$(RENAMECONVERT_PRESETS='web-ready = +200px+privacy' "$BIN" --convert "$TMP/short+web-ready.jpg" 2>&1)"
contains "preset: the shortcut converts" "$OUT" "[SUCCESS]"
contains "preset: the shortcut resizes" "$(magick identify -format '%wx%h' "$TMP/short.jpg" 2>/dev/null)" "200x150"
contains "preset: the shortcut cleans metadata" "$(magick identify -verbose "$TMP/short.jpg" 2>/dev/null | grep -c 'exif:GPS')" "0"
contains "preset: --parse shows the expansion" "$(RENAMECONVERT_PRESETS='web-ready = +200px+privacy' "$BIN" --parse "short+web-ready.jpg")" "web-ready"
cp "$PRIVACY_FIXTURE" "$TMP/nosuch+web-radyy.jpg"
contains "preset: an unknown shortcut is refused" \
    "$(RENAMECONVERT_PRESETS="$DEFAULTS" "$BIN" --convert "$TMP/nosuch+web-radyy.jpg" 2>&1)" "not a modifier I know"
contains "preset: a shortcut cannot replace a built-in" "$(RENAMECONVERT_PRESETS='min = +200px' "$BIN" --parse "short+min.jpg")" "modifiers: min"
contains "preset: a shortcut cannot be a format name" "$(RENAMECONVERT_PRESETS='pdf = +200px' "$BIN" --parse "short+pdf.jpg")" "modifiers: pdf"
mkdir -p "$TMP/folders/album+shrink"
magick -size 400x300 xc:navy "$TMP/folders/album+shrink/a.jpg" 2>/dev/null
contains "preset: a shortcut works on a folder" "$(RENAMECONVERT_PRESETS='shrink = +200px' "$BIN" --folder "$TMP/folders/album+shrink" 2>&1 | grep '^summary:')" "1 converted"
contains "preset: the folder shortcut resizes" "$(magick identify -format '%wx%h' "$TMP/folders/album/a.jpg" 2>/dev/null)" "200x150"

# The built-in shortcuts are real, usable, and replaceable.
contains "preset: web-ready is built in" "$DEFAULTS" "web-ready = +1200px"
contains "preset: share is built in" "$DEFAULTS" "share = +1200px+privacy"
contains "preset: email is built in" "$DEFAULTS" "email = +2mb"
contains "preset: podcast is built in" "$DEFAULTS" "podcast = +128kbps"

# The built-in list has to work on its own, with no saved list in the way. The suite
# must not read the user's own settings: they may have renamed or deleted a shortcut
# in Settings → Formats, and then the built-in list is (correctly) not in use.
magick -size 2000x1500 xc:teal "$TMP/big+web-ready.jpg" 2>/dev/null
contains "preset: a built-in converts without configuration" \
    "$(RENAMECONVERT_PRESETS="$DEFAULTS" "$BIN" --convert "$TMP/big+web-ready.jpg" 2>&1)" "[SUCCESS]"
contains "preset: the built-in resizes" "$(magick identify -format '%wx%h' "$TMP/big.jpg" 2>/dev/null)" "1200x900"

# Saving a list replaces the defaults; saving nothing removes every shortcut.
ONLY="$(RENAMECONVERT_PRESETS='only = +2mb' "$BIN" --presets 2>&1)"
contains "preset: an edited list replaces the defaults" "$ONLY" "only = +2mb"
contains "preset: the replaced default is gone" "$(printf '%s' "$ONLY" | grep -c 'web-ready')" "0"
contains "preset: an empty list means no shortcuts" "$(RENAMECONVERT_PRESETS='' "$BIN" --presets 2>&1)" "no shortcuts defined"
cp "$PRIVACY_FIXTURE" "$TMP/gone+web-ready.jpg"
contains "preset: a deleted shortcut is unknown" "$(RENAMECONVERT_PRESETS='' "$BIN" --convert "$TMP/gone+web-ready.jpg" 2>&1)" "not a modifier I know"

# The editor explains a line it cannot use instead of dropping it silently.
BAD="$(RENAMECONVERT_PRESETS=$'oops\ntypo = +privacyy' "$BIN" --presets 2>&1)"
contains "preset: a malformed line is reported" "$BAD" "line 1 skipped"
contains "preset: a misspelt modifier is reported in the editor" "$BAD" "not a modifier I know"

echo "▸ 22/25 Document privacy (+privacy on PDF, Word, OpenDocument, RTF, HTML and EPUB)..."
if command -v pandoc >/dev/null 2>&1; then
    DOC="$TMP/docs"; mkdir -p "$DOC"
    AUTHOR="Metadata Only"

    # PDF: the author lives in the Info dictionary. (The title page also shows the name as
    # *content*, which must be left alone — so the check is on pdfinfo's Author field, not text.)
    if command -v pdfinfo >/dev/null 2>&1; then
        pandoc -o "$DOC/report.pdf" --pdf-engine=tectonic --metadata author="$AUTHOR" <<< "Hello" 2>/dev/null
        if [[ -s "$DOC/report.pdf" ]]; then
            contains "docs: the PDF starts with an author" "$(pdfinfo "$DOC/report.pdf" | grep -c '^Author')" "1"
            mv "$DOC/report.pdf" "$DOC/report+privacy.pdf"
            contains "docs: a PDF is cleaned" "$("$BIN" --convert "$DOC/report+privacy.pdf" 2>&1)" "[SUCCESS]"
            contains "docs: the PDF author is gone" "$(pdfinfo "$DOC/report.pdf" | grep -c '^Author')" "0"
            contains "docs: the PDF producer is gone" "$(pdfinfo "$DOC/report.pdf" | grep -c '^Producer')" "0"
            contains "docs: the cleaned PDF still opens" "$(pdfinfo "$DOC/report.pdf" | grep -c '^Pages')" "1"
        else
            skip "docs: PDF author (tectonic could not build the fixture)"
        fi
    else
        skip "docs: PDF author (pdfinfo is missing)"
    fi

    # Word: docProps holds the author; comments and tracked changes hold it again next to the
    # words. Both must be removed, and the file must stay a valid package.
    pandoc -o "$DOC/build.docx" <<< "Hello"
    mkdir -p "$DOC/word-src"
    unzip -q "$DOC/build.docx" -d "$DOC/word-src"
    printf '%s' '<w:comments xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:comment w:id="1" w:author="Reviewer Name" w:initials="RN"><w:p/></w:comment></w:comments>' > "$DOC/word-src/word/comments.xml"
    (cd "$DOC/word-src" && zip -q -r -X "$DOC/comment+privacy.docx" .)
    contains "docs: a Word file is cleaned" "$("$BIN" --convert "$DOC/comment+privacy.docx" 2>&1)" "[SUCCESS]"
    contains "docs: docProps is removed" "$(unzip -Z1 "$DOC/comment.docx" | grep -c docProps)" "0"
    contains "docs: the comment author is removed" "$(unzip -p "$DOC/comment.docx" word/comments.xml 2>/dev/null | grep -c 'Reviewer Name')" "0"
    contains "docs: the Word package is still valid" "$(unzip -t "$DOC/comment.docx" 2>/dev/null | grep -c 'No errors detected')" "1"

    # A Word file can name its template, and that path often contains the user's name.
    pandoc -o "$DOC/tpl.docx" <<< "Hello"
    mkdir -p "$DOC/tpl-src"
    unzip -q "$DOC/tpl.docx" -d "$DOC/tpl-src"
    python3 - "$DOC/tpl-src/word/settings.xml" <<'PYEOF'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text = text.replace("</w:settings>", '<w:attachedTemplate xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:id="rId1"/></w:settings>')
open(path, "w", encoding="utf-8").write(text)
PYEOF
    printf '%s' '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/attachedTemplate" Target="file:///Users/janedoe/x.dotm" TargetMode="External"/></Relationships>' > "$DOC/tpl-src/word/_rels/settings.xml.rels"
    (cd "$DOC/tpl-src" && zip -q -r -X "$DOC/tpl+privacy.docx" .)
    rm -f "$DOC/tpl.docx" # free the name the conversion will produce
    contains "docs: a Word file with a template is cleaned" "$("$BIN" --convert "$DOC/tpl+privacy.docx" 2>&1)" "[SUCCESS]"
    contains "docs: the attached-template element is removed" "$(unzip -p "$DOC/tpl.docx" word/settings.xml | grep -c 'attachedTemplate')" "0"
    contains "docs: the file: relationship is removed" "$(unzip -p "$DOC/tpl.docx" word/_rels/settings.xml.rels 2>/dev/null | grep -c 'file:')" "0"
    mkdir -p "$DOC/final"; unzip -o -q "$DOC/comment.docx" -d "$DOC/final"
    contains "docs: [Content_Types] no longer points at docProps" "$(grep -c docProps "$DOC/final/[Content_Types].xml")" "0"

    # OpenDocument: meta.xml holds the author, settings.xml can hold a printer name.
    pandoc -o "$DOC/report.odt" --metadata author="$AUTHOR" <<< "Hello"
    check "docs: the ODT starts with an author" "unzip -p '$DOC/report.odt' meta.xml | grep -q '$AUTHOR'"
    mv "$DOC/report.odt" "$DOC/report+privacy.odt"
    contains "docs: an ODT is cleaned" "$("$BIN" --convert "$DOC/report+privacy.odt" 2>&1)" "[SUCCESS]"
    contains "docs: the ODT author is gone" "$(unzip -p "$DOC/report.odt" meta.xml | grep -c "$AUTHOR")" "0"
    contains "docs: the ODT still has a meta document" "$(unzip -p "$DOC/report.odt" meta.xml | grep -c 'document-meta')" "1"
    contains "docs: ODT settings are removed" "$(unzip -Z1 "$DOC/report.odt" | grep -c 'settings.xml')" "0"

    # Tracked changes and comments name their author inside content.xml.
    pandoc -o "$DOC/tracked.odt" <<< "Hello"
    mkdir -p "$DOC/odt-src"
    unzip -q "$DOC/tracked.odt" -d "$DOC/odt-src"
    python3 - "$DOC/odt-src/content.xml" <<'PYEOF'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
text = text.replace("</office:body>", "<dc:creator>Change Author</dc:creator></office:body>")
open(path, "w", encoding="utf-8").write(text)
PYEOF
    (cd "$DOC/odt-src" && zip -q -r -X "$DOC/tracked+privacy.odt" .)
    rm -f "$DOC/tracked.odt" # free the name the conversion will produce
    contains "docs: an ODT with a tracked change is cleaned" "$("$BIN" --convert "$DOC/tracked+privacy.odt" 2>&1)" "[SUCCESS]"
    contains "docs: the tracked-change author is blanked" "$(unzip -p "$DOC/tracked.odt" content.xml | grep -c 'Change Author')" "0"

    # EPUB: the author is in the package document; mimetype must stay the first entry.
    pandoc -o "$DOC/book.epub" --metadata author="$AUTHOR" <<< "Hello"
    contains "docs: the EPUB starts with an author" "$(unzip -p "$DOC/book.epub" "$(unzip -Z1 "$DOC/book.epub" | grep '.opf$')" | grep -c "$AUTHOR")" "1"
    mv "$DOC/book.epub" "$DOC/book+privacy.epub"
    contains "docs: an EPUB is cleaned" "$("$BIN" --convert "$DOC/book+privacy.epub" 2>&1)" "[SUCCESS]"
    contains "docs: the EPUB author is gone" "$(unzip -p "$DOC/book.epub" "$(unzip -Z1 "$DOC/book.epub" | grep '.opf$')" | grep -c "$AUTHOR")" "0"
    contains "docs: the EPUB mimetype is still first" "$(unzip -Z1 "$DOC/book.epub" | head -1)" "mimetype"

    # HTML: the author is a meta tag.
    pandoc -s -o "$DOC/page.html" --metadata author="$AUTHOR" <<< "Hello"
    printf '%s' '<!-- saved from url=(0014)about:internet -->' >> "$DOC/page.html"
    contains "docs: the HTML starts with an author meta tag" "$(grep -ic 'name="author"' "$DOC/page.html")" "1"
    contains "docs: the HTML starts with a saved-from comment" "$(grep -c 'saved from' "$DOC/page.html")" "1"
    mv "$DOC/page.html" "$DOC/page+privacy.html"
    contains "docs: an HTML page is cleaned" "$("$BIN" --convert "$DOC/page+privacy.html" 2>&1)" "[SUCCESS]"
    contains "docs: the HTML author meta tag is gone" "$(grep -ic 'name="author"' "$DOC/page.html")" "0"
    contains "docs: the saved-from comment is gone" "$(grep -c 'saved from' "$DOC/page.html")" "0"

    # RTF: the author is in the {\info} group.
    printf '{\\rtf1\\ansi{\\info{\\author %s}{\\company Acme}}{\\*\\generator Test;}{\\*\\template C:\\\\Users\\\\janedoe\\\\x.dot}Hello}' "$AUTHOR" > "$DOC/note+privacy.rtf"
    contains "docs: the RTF starts with an author" "$(grep -c "$AUTHOR" "$DOC/note+privacy.rtf")" "1"
    contains "docs: an RTF is cleaned" "$("$BIN" --convert "$DOC/note+privacy.rtf" 2>&1)" "[SUCCESS]"
    contains "docs: the RTF author, company and template are gone" "$(grep -c -e "$AUTHOR" -e Acme -e janedoe "$DOC/note.rtf")" "0"
    contains "docs: the RTF still starts correctly" "$(head -c 12 "$DOC/note.rtf")" "{\\rtf1\\ansi"
else
    skip "document privacy (pandoc is missing)"
fi

# Every place a PDF name can hide, in one hand-built file: the referenced Info dictionary, an
# unreferenced object that still holds one, an inline /PieceInfo, a /Thumb, the file /ID and an
# uncompressed XMP packet. This needs only python3.
if command -v python3 >/dev/null 2>&1; then
    python3 - "$TMP/rich+privacy.pdf" <<'PYEOF'
import sys
objects = {
    1: b"<< /Type /Catalog /Pages 2 0 R /Metadata 6 0 R >>",
    2: b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    3: b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] /Contents 4 0 R /Thumb 7 0 R "
       b"/PieceInfo << /App << /LastModified (D:20080101000000Z) /Private (Private Person) >> >> >>",
    4: b"<< /Length 0 >>\nstream\n\nendstream",
    5: b"<< /Author (Leftover Person) /Producer (Some Tool 1.0) /Creator (Jane Q Doe) "
       b"/CreationDate (D:20080101000000Z) >>",
    6: b"<< /Type /Metadata /Subtype /XML /Length 96 >>\nstream\n"
       b'<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><!-- XMP Person --><?xpacket end="w"?>'
       b"\nendstream",
    7: b"<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray "
       b"/BitsPerComponent 8 /Length 1 >>\nstream\n\x00\nendstream",
}
out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
offsets = {}
for number in sorted(objects):
    offsets[number] = len(out)
    out += ("%d 0 obj\n" % number).encode() + objects[number] + b"\nendobj\n"
xref = len(out)
out += ("xref\n0 %d\n" % (len(objects) + 1)).encode() + b"0000000000 65535 f \n"
for number in sorted(objects):
    out += ("%010d 00000 n \n" % offsets[number]).encode()
out += ("trailer\n<< /Size %d /Root 1 0 R /Info 5 0 R /ID [<0123456789abcdef><0123456789abcdef>] >>\n"
        "startxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref)).encode()
open(sys.argv[1], "wb").write(out)
PYEOF
    contains "docs: the rich PDF is cleaned" "$("$BIN" --convert "$TMP/rich+privacy.pdf" 2>&1)" "[SUCCESS]"
    for MARKER in "Jane Q Doe" "Leftover Person" "Private Person" "XMP Person" "Some Tool" "/Info " "/Metadata" "/PieceInfo" "/Thumb" "/ID " "xpacket"; do
        contains "docs: the rich PDF has no $MARKER" "$(grep -ac "$MARKER" "$TMP/rich.pdf")" "0"
    done
    if command -v pdfinfo >/dev/null 2>&1; then
        pdfinfo "$TMP/rich.pdf" >/dev/null 2>&1
        contains "docs: the cleaned rich PDF still opens" "$?" "0"
    else
        skip "docs: rich PDF opens (pdfinfo is missing)"
    fi
else
    skip "docs: rich PDF metadata (python3 is missing)"
fi

# A plain text file has nowhere to hide a name, and the row says so.
printf 'plain notes\n' > "$TMP/notes+privacy.txt"
contains "docs: a text file has no hidden properties" "$("$BIN" --convert "$TMP/notes+privacy.txt" 2>&1)" "no hidden properties"
# A result that can hold neither the picture nor the document properties is refused.
cp "$TMP/source.md" "$TMP/paper+privacy.mp4" 2>/dev/null || printf 'x\n' > "$TMP/paper+privacy.mp4"
contains "docs: an uncleanable result is refused" "$("$BIN" --convert "$TMP/paper+privacy.mp4" 2>&1)" "cannot be cleaned"
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -f lavfi -i "testsrc=size=160x120:duration=1" -c:v libx264 -pix_fmt yuv420p "$TMP/tinyclip.mp4" -loglevel error -y >/dev/null 2>&1
    cp "$TMP/tinyclip.mp4" "$TMP/movie+privacy.mp4"
    # A video's own tags are removed now (section 24), so this is no longer a refusal.
    contains "docs: a video's own metadata is cleaned" "$("$BIN" --convert "$TMP/movie+privacy.mp4" 2>&1)" "[SUCCESS]"
fi

echo "▸ 23/25 Speech to text (a recording renamed to .txt)..."
if command -v say >/dev/null 2>&1 && say -o "$TMP/speech.aiff" "The quick brown fox jumps over the lazy dog" 2>/dev/null && [[ -s "$TMP/speech.aiff" ]]; then
    # Routing, the written file and the Trash name, without needing the permission dialog.
    cp "$TMP/speech.aiff" "$TMP/talk.txt"
    OUT="$(RENAMECONVERT_SPEECH_FAKE='hello from the test hook' "$BIN" --convert "$TMP/talk.txt" 2>&1)"
    contains "speech: a recording becomes text" "$OUT" "[SUCCESS]"
    contains "speech: the transcript is written" "$(cat "$TMP/talk.txt")" "hello from the test hook"
    check "speech: the recording is in the Trash under its real format" "ls \"$HOME/.Trash\" | grep -q 'talk-original'"

    cp "$TMP/speech.aiff" "$TMP/voice+transcribe.md"
    contains "speech: +transcribe is accepted for .md" "$(RENAMECONVERT_SPEECH_FAKE='notes' "$BIN" --convert "$TMP/voice+transcribe.md" 2>&1)" "[SUCCESS]"
    contains "speech: +transcribe wrote the .md file" "$(cat "$TMP/voice.md")" "notes"

    # .markdown is the same format as .md: a recording renamed .markdown is transcribed too.
    cp "$TMP/speech.aiff" "$TMP/voice.markdown"
    contains "speech: a recording can become .markdown" "$(RENAMECONVERT_SPEECH_FAKE='notes' "$BIN" --convert "$TMP/voice.markdown" 2>&1)" "[SUCCESS]"
    contains "speech: the .markdown file has the transcript" "$(cat "$TMP/voice.markdown")" "notes"

    cp "$TMP/speech.aiff" "$TMP/read+ocr.txt"
    contains "speech: +ocr on a recording points at the .txt name" "$("$BIN" --convert "$TMP/read+ocr.txt" 2>&1)" "To turn speech into text, rename it to read.txt"
    magick -size 20x20 xc:white "$TMP/pic.png" 2>/dev/null
    cp "$TMP/pic.png" "$TMP/snap+transcribe.jpg"
    contains "speech: +transcribe on a picture points at +ocr" "$("$BIN" --convert "$TMP/snap+transcribe.jpg" 2>&1 | grep '^result:')" "+ocr"

    # Per-file language modifier (+hindi): accepted for a recording becoming text, refused
    # with guidance elsewhere, and refused by name when no model is installed. The accepted
    # case needs a Hindi model on the machine (the fake hook bypasses recognition, not the
    # modifier rules), so it is gated on the installed list and skips with a reason.
    if "$BIN" --speech languages 2>/dev/null | grep -qx '  hi-IN'; then
        cp "$TMP/speech.aiff" "$TMP/hindi-talk+hindi.txt"
        contains "speech: +hindi is accepted for .txt" "$(RENAMECONVERT_SPEECH_FAKE='namaste' "$BIN" --convert "$TMP/hindi-talk+hindi.txt" 2>&1)" "[SUCCESS]"
        contains "speech: +hindi wrote the transcript" "$(cat "$TMP/hindi-talk.txt")" "namaste"
        cp "$TMP/speech.aiff" "$TMP/clip+hindi.mp3"
        contains "speech: +hindi on a sound file points at .txt" "$("$BIN" --convert "$TMP/clip+hindi.mp3" 2>&1 | grep '^result:')" "+hindi.txt"
        cp "$TMP/pic.png" "$TMP/snap+hindi.jpg"
        contains "speech: +hindi on a picture points at +ocr" "$("$BIN" --convert "$TMP/snap+hindi.jpg" 2>&1 | grep '^result:')" "+ocr"
    else
        skip "speech: +hindi is accepted for .txt (no Hindi model on this machine)"
        skip "speech: +hindi wrote the transcript (no Hindi model on this machine)"
        skip "speech: +hindi on a sound file points at .txt (no Hindi model on this machine)"
        skip "speech: +hindi on a picture points at +ocr (no Hindi model on this machine)"
    fi
    if "$BIN" --speech languages 2>/dev/null | grep -qx '  mr-IN'; then
        skip "speech: a language without a model is refused by name (Marathi model is installed here)"
    else
        cp "$TMP/speech.aiff" "$TMP/marathi-talk+marathi.txt"
        contains "speech: a language without a model is refused by name" "$("$BIN" --convert "$TMP/marathi-talk+marathi.txt" 2>&1 | grep '^result:')" "no on-device model"
    fi

    # The staged-copy cleanup must not delete a correctly-named source. This is the Finder
    # service shape (media filename kept; transcribe modifier + .txt target supplied by the
    # caller) — the watcher shape always copies first and could never reach the bug. The fake
    # hook runs after staging, so this fails if cleanup deletes the source: the router's Trash
    # step then fails and no transcript is written. (Proven by removing the guard: this check
    # went red, then green again with it restored.)
    cp "$TMP/speech.aiff" "$TMP/stagecall.aiff"
    OUT="$(RENAMECONVERT_SPEECH_FAKE='kept safe' RENAMECONVERT_HISTORY_FILE="$TMP/stage-history.json" "$BIN" --transcribe "$TMP/stagecall.aiff" 2>&1)"
    contains "speech: a correctly-named recording transcribes" "$OUT" "[SUCCESS]"
    contains "speech: the transcript is written beside it" "$(cat "$TMP/stagecall.txt")" "kept safe"
    check "speech: the source survives in the Trash (not deleted)" "ls \"$HOME/.Trash\" | grep -q 'stagecall-original'"

    # Text to speech: a text file renamed to an audio extension is read aloud (the `say`
    # command, so this runs headless), in the voice of the text's script; a script with no
    # installed voice is refused by name, never spoken in the wrong language.
    printf 'The quick brown fox jumps over the lazy dog.\n' > "$TMP/tts.txt"
    cp "$TMP/tts.txt" "$TMP/tts.mp3"
    contains "tts: a text file becomes mp3 audio" "$("$BIN" --convert "$TMP/tts.mp3" 2>&1)" "[SUCCESS]"
    check "tts: the mp3 is real audio" "ffprobe -hide_banner -i \"$TMP/tts.mp3\" 2>&1 | grep -q 'Audio: mp3'"
    cp "$TMP/tts.txt" "$TMP/tts.wav"
    contains "tts: a text file becomes wav audio" "$("$BIN" --convert "$TMP/tts.wav" 2>&1)" "[SUCCESS]"
    if "$BIN" --voices 2>/dev/null | grep -qx 'hi-IN'; then
        printf 'नमस्ते, मैं हिंदी में बोल रहा हूँ।\n' > "$TMP/tts-hindi.txt"
        cp "$TMP/tts-hindi.txt" "$TMP/tts-hindi.mp3"
        contains "tts: Hindi script is spoken by the Hindi voice" "$("$BIN" --convert "$TMP/tts-hindi.mp3" 2>&1)" "[SUCCESS]"
    else
        skip "tts: Hindi script (no Hindi voice on this machine)"
    fi
    if "$BIN" --voices 2>/dev/null | grep -qx 'gu-IN'; then
        skip "tts: script-without-voice refusal (a voice is installed here)"
    else
        printf 'નમસ્તે, આ એક પરીક્ષણ છે।\n' > "$TMP/tts-guj.txt"
        cp "$TMP/tts-guj.txt" "$TMP/tts-guj.mp3"
        contains "tts: a script with no voice is refused by name" "$("$BIN" --convert "$TMP/tts-guj.mp3" 2>&1 | grep '^result:')" "No voice for gu-IN"
    fi

    # The Convert chooser's offer list, through the same --formats surface the panel uses.
    # Kind allowlists keep a picture from being offered video (the planner alone accepts it
    # via FFmpeg) and keep pdf on offer for pictures and documents.
    contains "formats: a picture offers pdf" "$("$BIN" --formats "$TMP/base.png" 2>/dev/null)" "pdf"
    check "formats: a picture is not offered mp4" "! \"$BIN\" --formats \"$TMP/base.png\" 2>/dev/null | grep -qx mp4"
    contains "formats: a recording offers txt" "$("$BIN" --formats "$TMP/speech.aiff" 2>/dev/null)" "txt"
    check "formats: a recording is not offered jpg" "! \"$BIN\" --formats \"$TMP/speech.aiff\" 2>/dev/null | grep -qx jpg"
    contains "formats: a document offers pdf" "$("$BIN" --formats "$TMP/source.md" 2>/dev/null)" "pdf"
    check "formats: a document is not offered mp4" "! \"$BIN\" --formats \"$TMP/source.md\" 2>/dev/null | grep -qx mp4"

    # Destination naming for an override conversion with no modifiers (the chooser's common
    # case): the output must carry the chosen extension, not the source filename. With the
    # old destinationName rule this wrote PDF bytes into a file still named .jpg.
    cp "$TMP/base.png" "$TMP/to-test.jpg"
    OUT="$(RENAMECONVERT_HISTORY_FILE="$TMP/stage-history.json" "$BIN" --to pdf "$TMP/to-test.jpg" 2>&1)"
    contains "formats: --to pdf converts" "$OUT" "[SUCCESS]"
    check "formats: the pdf lands in a .pdf file" "file -b \"$TMP/to-test.pdf\" 2>/dev/null | grep -q PDF"
    check "formats: the misnamed original is in the Trash" "ls \"$HOME/.Trash\" | grep -q 'to-test-original.png'"
    if command -v ffmpeg >/dev/null 2>&1; then
        [[ -s "$TMP/tinyclip.mp4" ]] || ffmpeg -f lavfi -i "testsrc=size=160x120:duration=1" -c:v libx264 -pix_fmt yuv420p "$TMP/tinyclip.mp4" -loglevel error -y >/dev/null 2>&1
        cp "$TMP/tinyclip.mp4" "$TMP/film.txt"
        contains "speech: a video's soundtrack can be transcribed" "$(RENAMECONVERT_SPEECH_FAKE='words' "$BIN" --convert "$TMP/film.txt" 2>&1)" "[SUCCESS]"
        cp "$TMP/tinyclip.mp4" "$TMP/film+transcribe.mp4"
        contains "speech: +transcribe needs a text name" "$("$BIN" --convert "$TMP/film+transcribe.mp4" 2>&1 | grep '^result:')" "writes a text file"
    fi

    # --- The Settings button that asks for the permission -----------------------------
    # A terminal binary can never be granted Speech Recognition (macOS attributes the
    # request to the terminal), so the wording of the button is what the suite can reach.
    # `--speech summary` is the headless path for it: every state, one line each.
    SUMMARY="$("$BIN" --speech summary 2>&1)"
    contains "speech: the button offers to ask macOS when it was never asked" \
        "$SUMMARY" "notDetermined | Not asked yet"
    contains "speech: the button says allowed when it is allowed" \
        "$SUMMARY" "authorized | Allowed."
    contains "speech: the button says refused when it is refused" \
        "$SUMMARY" "denied | Refused."
    contains "speech: the button says blocked when a policy blocks it" \
        "$SUMMARY" "restricted | Not allowed on this Mac"
    contains "speech: the button asks macOS only before the answer is known" \
        "$SUMMARY" "notDetermined | Not asked yet. macOS will ask once, and remember your answer. | Allow speech"
    contains "speech: a decided permission can only be changed in System Settings" \
        "$SUMMARY" "denied | Refused. macOS will not ask again — change it in System Settings. | Open System Settings"
    contains "speech: the model line says where to get the model" \
        "$SUMMARY" "turn on Dictation"
    contains "speech: the model line names the language" \
        "$SUMMARY" "On-device model for en_"
    contains "speech: the dialog says the recording never leaves the Mac" \
        "$SUMMARY" "the recording is never sent to Apple"
    contains "speech: the dialog says the recognition happens on this Mac" \
        "$SUMMARY" "The recognition happens on this Mac"
    contains "speech: the dialog says nothing happens until allowed" \
        "$SUMMARY" "Nothing happens until you allow it"
    contains "speech: the dialog offers a way out" \
        "$SUMMARY" "dialog title: Allow speech to text?"
    # The live report carries the same wording, so the row on screen cannot drift from it.
    LIVE="$("$BIN" --speech 2>&1)"
    contains "speech: the live status has a sentence" "$LIVE" "status: "
    contains "speech: the live status has a button" "$LIVE" "button: "
    contains "speech: the live status has the model line" "$LIVE" "model: "
    contains "speech: the summary says whether macOS can be asked at all" "$SUMMARY" "prompt safety | "
    contains "speech: the live report says whether macOS can be asked at all" "$LIVE" "prompt: "
    # The transcription language can be pinned (QA env; the GUI picker is the same choice saved
    # in defaults). Without a pin this Mac reports its system language (en_…); with one it must
    # report the pin, or a Hindi recording would silently be listened to as English.
    contains "speech: the language pin is honoured" "$(RENAMECONVERT_SPEECH_LOCALE=hi-IN "$BIN" --speech 2>/dev/null)" "language: hi-IN"

    # --- The app must never be killed by asking for the permission the wrong way -------
    # macOS attributes a permission prompt to the process that started the app. A copy
    # started from a terminal is attributed to Terminal, whose Info.plist carries no
    # `NSSpeechRecognitionUsageDescription` — so macOS kills the app instead of asking.
    # Measured: exit 134 (SIGABRT) and a crash report with `termination.namespace = "TCC"`.
    # The app now refuses before asking, and says why.
    BUNDLE_BIN="build/RenameConvert.app/Contents/MacOS/RenameConvert"
    if [[ -x "$BUNDLE_BIN" ]]; then
        # Who started the copy decides the wording, so test both cases explicitly rather than
        # trusting the ambient environment (CI runs the binary from a bare shell, where
        # `__CFBundleIdentifier` is absent; a Terminal sets it to com.apple.Terminal).
        GUARD_TERMINAL="$(env __CFBundleIdentifier=com.apple.Terminal "$BUNDLE_BIN" --speech 2>&1)"
        contains "speech: a terminal-started copy refuses to ask macOS" "$GUARD_TERMINAL" "prompt: blocked"
        contains "speech: the refusal names who started the copy" "$GUARD_TERMINAL" "started by Terminal"
        contains "speech: the refusal says what to do instead" "$GUARD_TERMINAL" "from Applications"
        GUARD_NONE="$(env -u __CFBundleIdentifier "$BUNDLE_BIN" --speech 2>&1)"
        contains "speech: a copy with no starter refuses to ask macOS" "$GUARD_NONE" "prompt: blocked"
        contains "speech: the no-starter refusal explains itself" "$GUARD_NONE" "macOS did not start this copy"
        contains "speech: the no-starter refusal says what to do instead" "$GUARD_NONE" "from Applications"
        GUARD_SAFE="$(env __CFBundleIdentifier=com.param.renameconvert "$BUNDLE_BIN" --speech 2>&1)"
        contains "speech: a macOS-started copy may ask" "$GUARD_SAFE" "prompt: safe"
        # The old crash path, forced: the prompt is requested anyway.
        if [[ -s "$TMP/speech.aiff" ]]; then
            cp "$TMP/speech.aiff" "$TMP/guard.txt"
            OUT="$(RENAMECONVERT_SPEECH_PROMPT=1 "$BUNDLE_BIN" --convert "$TMP/guard.txt" 2>&1)"; RC=$?
            check "speech: a terminal-started copy is not killed by asking" "[[ $RC -ne 134 ]]"
            contains "speech: the refusal is a plain message, not a crash" "$OUT" "permission was not granted"
            check "speech: the refused recording was left alone" "[[ -f '$TMP/guard.txt' ]]"
        fi
    fi

    # --- Opening the Settings window on a tab ----------------------------------------
    # `--settings tools` is the headless path to the Tools tab, so QA can reach the
    # speech row without clicking through four tabs. A wrong tab name must be refused
    # rather than silently opening the first one.
    contains "settings: the help mentions the flag" "$("$BIN" --help 2>&1)" "--settings [tab]"
    contains "settings: a wrong tab name is refused" "$("$BIN" --settings nosuchtab 2>&1)" "Unknown tab: nosuchtab"
    contains "settings: the refusal lists the real tabs" "$("$BIN" --settings nosuchtab 2>&1)" "folders, formats, tools, about"
    check "settings: a wrong tab name exits non-zero" "[[ $('"$BIN"' --settings nosuchtab >/dev/null 2>&1; echo $?) -ne 0 ]]"
    check "settings: a missing tab name exits non-zero" "[[ $('"$BIN"' --settings >/dev/null 2>&1; echo $?) -ne 0 ]]"
    contains "settings: a missing tab name explains itself" "$("$BIN" --settings 2>&1)" "Usage: RenameConvert --settings"

    # Without permission the run must say so rather than pretend. (The suite never raises the
    # system dialog; RENAMECONVERT_SPEECH_PROMPT=0 makes that explicit.)
    cp "$TMP/speech.aiff" "$TMP/quiet.txt"
    # The permission belongs to the app it was granted to. The suite itself uses the built
    # binary; an installed app can be named explicitly with RENAMECONVERT_SPEECH_BIN, and is
    # only ever run with a time limit so an older build cannot start its GUI and hang the run.
    SPEECH_BIN="$BIN"
    if [[ -n "${RENAMECONVERT_SPEECH_BIN:-}" && -x "${RENAMECONVERT_SPEECH_BIN:-}" ]]; then
        SPEECH_BIN="$RENAMECONVERT_SPEECH_BIN"
    fi
    if [[ "$(bounded 15 "$SPEECH_BIN" --speech 2>/dev/null)" == *authorized* ]]; then
        OUT="$(RENAMECONVERT_SPEECH_PROMPT=0 "$SPEECH_BIN" --convert "$TMP/quiet.txt" 2>&1)"
        contains "speech: real recognition succeeds" "$OUT" "[SUCCESS]"
        WORDS="$(tr 'A-Z' 'a-z' < "$TMP/quiet.txt")"
        contains "speech: the real transcript has the words" "$WORDS" "quick brown fox"
        # Regression (2026-12-10): a long recording renamed .txt failed with "Nothing was
        # transcribed ... within 30 seconds" because the time budget was measured from the
        # .txt name, which AVFoundation cannot open. Looping the fixture makes a recording
        # that takes longer than 30s to transcribe, so this can only pass when the budget
        # comes from the staged copy. The phrase count also guards the partial-results
        # merge: revised snapshots appended again would run far past the loop count.
        if command -v ffmpeg >/dev/null 2>&1; then
            LOOPS=160
            ffmpeg -hide_banner -loglevel error -y -stream_loop $((LOOPS - 1)) -i "$TMP/speech.aiff" -c copy "$TMP/long.aiff" >/dev/null 2>&1
            if [[ -s "$TMP/long.aiff" ]]; then
                cp "$TMP/long.aiff" "$TMP/longtalk.txt"
                OUT="$(RENAMECONVERT_SPEECH_PROMPT=0 "$SPEECH_BIN" --convert "$TMP/longtalk.txt" 2>&1)"
                contains "speech: a long recording renamed .txt is transcribed" "$OUT" "[SUCCESS]"
                LONG="$(tr 'A-Z' 'a-z' < "$TMP/longtalk.txt")"
                COUNT="$(printf '%s' "$LONG" | grep -o "quick brown fox" | wc -l | tr -d ' ')"
                # The loops butt-joint with no silence, so the recogniser occasionally repeats
                # a phrase at a boundary (179 measured for 160 loops); the bound only has to
                # catch the old merge, which appended the growing transcript at every revision.
                check "speech: the long transcript is one copy, not repeated snapshots" "[[ $COUNT -ge 100 && $COUNT -le 220 ]]"
            else
                skip "speech: long recording (the looped fixture could not be made)"
            fi
        else
            skip "speech: long recording (ffmpeg is missing)"
        fi
    else
        contains "speech: without permission it says so" "$(RENAMECONVERT_SPEECH_PROMPT=0 "$BIN" --convert "$TMP/quiet.txt" 2>&1)" "permission was not granted"
        skip "speech: real recognition (grant Speech Recognition to the app, then run again)"
    fi
else
    skip "speech to text (say could not make a fixture)"
fi

# --- Persistent history: conversion rows survive relaunches -------------------
# RENAMECONVERT_HISTORY_FILE points AppState at the suite's own file, so the user's
# real history is never read or written here. Two separate --picked processes must
# accumulate: the second run starts with the first row already loaded, which is also
# why --picked waits for a record id it has not seen before.
cp "$TMP/base.png" "$TMP/hist1.jpg"
OUT="$(RENAMECONVERT_HISTORY_FILE="$TMP/history.json" "$BIN" --picked "$TMP/hist1.jpg" 2>&1)"
contains "history: a picked conversion is recorded" "$OUT" "[SUCCESS]"
cp "$TMP/base.png" "$TMP/hist2.jpg"
OUT="$(RENAMECONVERT_HISTORY_FILE="$TMP/history.json" "$BIN" --picked "$TMP/hist2.jpg" 2>&1)"
contains "history: a second picked conversion is recorded" "$OUT" "[SUCCESS]"
check "history: both records survived into the file" "[[ \$(grep -o '\"sourceName\"' "$TMP/history.json" | wc -l) -eq 2 ]]"
check "history: records carry their undo entry" "[[ \$(grep -o '\"undoTrashPath\":\"[^\"]*\"' "$TMP/history.json" | wc -l) -ge 1 ]]"
# The staged-copy cleanup must never delete the source when stageCopy returned it unchanged
# (correct-extension filename, e.g. the Finder Transcribe service): that deleted the user's
# recording after recognition and the router then discarded the transcript (2026-12-10).
check "speech: staged-copy cleanup cannot delete the source" "grep -q 'if spoken != url' Sources/Engines/SpeechEngine.swift"

echo "▸ 24/25 Media privacy and the privacy-check hook…"
if command -v ffmpeg >/dev/null 2>&1; then
    # A recording carrying the things that identify a person: a title, an artist, a comment, a
    # copyright, a date and the location tag a phone writes.
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=160x120:rate=10:duration=2" \
        -f lavfi -i "sine=frequency=440:duration=2" \
        -metadata title="Secret Title" -metadata artist="Jane Doe" \
        -metadata comment="private note" -metadata date="2020-01-01" -metadata copyright="ACME" \
        -metadata location="+12.34+56.78/" \
        -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest "$TMP/mpriv-tagged.mp4"
    cp "$TMP/mpriv-tagged.mp4" "$TMP/mpriv-clip+privacy.mp4"
    OUT="$("$BIN" --convert "$TMP/mpriv-clip+privacy.mp4" 2>&1)"
    contains "media privacy: the conversion succeeded" "$OUT" "[SUCCESS]"
    contains "media privacy: the row says the streams were kept" "$OUT" "streams unchanged"
    contains "media privacy: the title is gone" "$(ffprobe -v error -show_format "$TMP/mpriv-clip.mp4" 2>/dev/null | grep -ci 'TAG:title')" "0"
    contains "media privacy: the artist is gone" "$(ffprobe -v error -show_format "$TMP/mpriv-clip.mp4" 2>/dev/null | grep -ci 'TAG:artist')" "0"
    contains "media privacy: the comment is gone" "$(ffprobe -v error -show_format "$TMP/mpriv-clip.mp4" 2>/dev/null | grep -ci 'TAG:comment')" "0"
    contains "media privacy: the copyright is gone" "$(ffprobe -v error -show_format "$TMP/mpriv-clip.mp4" 2>/dev/null | grep -ci 'TAG:copyright')" "0"
    contains "media privacy: the location tag is gone" "$(ffprobe -v error -show_format "$TMP/mpriv-clip.mp4" 2>/dev/null | grep -ci 'location')" "0"
    contains "media privacy: no name is left in the bytes" "$(python3 -c "d=open('$TMP/mpriv-clip.mp4','rb').read(); print(1 if b'Jane Doe' not in d and b'Secret Title' not in d and b'private note' not in d and b'ACME' not in d else 0)")" "1"
    # The picture and the sound must be the same bytes as before.
    ffmpeg -v error -i "$TMP/mpriv-tagged.mp4" -f framemd5 - 2>/dev/null | grep -v '^#' > "$TMP/mpriv-before.md5"
    ffmpeg -v error -i "$TMP/mpriv-clip.mp4" -f framemd5 - 2>/dev/null | grep -v '^#' > "$TMP/mpriv-after.md5"
    contains "media privacy: every frame is identical" "$(cmp -s "$TMP/mpriv-before.md5" "$TMP/mpriv-after.md5" && echo same || echo different)" "same"
    BEFORE_AUDIO="$(ffmpeg -v error -i "$TMP/mpriv-tagged.mp4" -map 0:a -f md5 - 2>/dev/null)"
    AFTER_AUDIO="$(ffmpeg -v error -i "$TMP/mpriv-clip.mp4" -map 0:a -f md5 - 2>/dev/null)"
    contains "media privacy: the sound is identical" "$AFTER_AUDIO" "$BEFORE_AUDIO"

    # An audio file: its ID3 tags go and the sound stays.
    ffmpeg -hide_banner -loglevel error -y -i "$TMP/mpriv-tagged.mp4" -vn -c:a copy \
        -metadata title="Secret Title" -metadata artist="Jane Doe" "$TMP/mpriv-tagged.m4a"
    cp "$TMP/mpriv-tagged.m4a" "$TMP/mpriv-song+privacy.m4a"
    contains "media privacy: an audio file is cleaned" "$("$BIN" --convert "$TMP/mpriv-song+privacy.m4a" 2>&1)" "[SUCCESS]"
    contains "media privacy: the audio title is gone" "$(ffprobe -v error -show_format "$TMP/mpriv-song.m4a" 2>/dev/null | grep -ci 'TAG:title')" "0"
    contains "media privacy: the audio artist is gone" "$(ffprobe -v error -show_format "$TMP/mpriv-song.m4a" 2>/dev/null | grep -ci 'TAG:artist')" "0"
    contains "media privacy: no name is left in the audio bytes" "$(python3 -c "d=open('$TMP/mpriv-song.m4a','rb').read(); print(1 if b'Jane Doe' not in d and b'Secret Title' not in d else 0)")" "1"

    # A video that becomes a picture: the picture is cleaned on the way out.
    cp "$TMP/mpriv-tagged.mp4" "$TMP/mpriv-shot+privacy.jpg"
    contains "media privacy: a video becomes a clean picture" "$("$BIN" --convert "$TMP/mpriv-shot+privacy.jpg" 2>&1)" "[SUCCESS]"
    contains "media privacy: the picture carries no camera text" "$(magick identify -verbose "$TMP/mpriv-shot.jpg" 2>/dev/null | grep -ci 'exif:')" "0"

    # +mute and +privacy together: the sound goes and the picture is still copied unchanged.
    cp "$TMP/mpriv-tagged.mp4" "$TMP/mpriv-quiet+privacy+mute.mp4"
    "$BIN" --convert "$TMP/mpriv-quiet+privacy+mute.mp4" >/dev/null 2>&1
    check "media privacy: +mute still drops the sound" "[[ -z \"\$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 '$TMP/mpriv-quiet.mp4' 2>/dev/null)\" ]]"

    # A size limit needs a re-encode; the result is still clean and the row says so.
    cp "$TMP/mpriv-tagged.mp4" "$TMP/mpriv-small+5mb+privacy.mp4"
    OUT="$("$BIN" --convert "$TMP/mpriv-small+5mb+privacy.mp4" 2>&1)"
    contains "media privacy: a size limit still cleans" "$OUT" "[SUCCESS]"
    contains "media privacy: the row says the streams were re-encoded" "$OUT" "streams re-encoded"
    contains "media privacy: the title is gone after re-encoding" "$(ffprobe -v error -show_format "$TMP/mpriv-small.mp4" 2>/dev/null | grep -ci 'TAG:title')" "0"

    # A sound cannot become a text file with +privacy: the words would still be there, but the
    # file's own properties could not be removed.
    cp "$TMP/mpriv-tagged.m4a" "$TMP/mpriv-song+privacy.txt"
    contains "media privacy: a sound cannot become a clean text file" "$("$BIN" --convert "$TMP/mpriv-song+privacy.txt" 2>&1)" "cannot be cleaned"
    # A video cannot become a document with +privacy either.
    cp "$TMP/mpriv-tagged.mp4" "$TMP/mpriv-film+privacy.txt"
    contains "media privacy: a video cannot become a clean text file" "$("$BIN" --convert "$TMP/mpriv-film+privacy.txt" 2>&1)" "cannot be cleaned"

    # A codec the target cannot hold (Apple Lossless inside an ADTS file): the copy is not
    # possible, so the app converts instead — and the result is still clean.
    ffmpeg -hide_banner -loglevel error -y -i "$TMP/mpriv-tagged.m4a" -c:a alac \
        -metadata title="Secret Title" -metadata artist="Jane Doe" "$TMP/mpriv-lossless.m4a"
    cp "$TMP/mpriv-lossless.m4a" "$TMP/mpriv-alac+privacy.aac"
    OUT="$("$BIN" --convert "$TMP/mpriv-alac+privacy.aac" 2>&1)"
    contains "media privacy: a codec the target cannot hold still cleans" "$OUT" "[SUCCESS]"
    contains "media privacy: the fallback says the streams were re-encoded" "$OUT" "streams re-encoded"
    contains "media privacy: the title is gone after the fallback" "$(ffprobe -v error -show_format "$TMP/mpriv-alac.aac" 2>/dev/null | grep -ci 'TAG:title')" "0"
else
    echo "  … ffmpeg missing, skipping"
fi

# The privacy-check hook: can this file be made clean? It works on a copy, so the file itself
# is never touched.
contains "privacy check: the help mentions the hook" "$("$BIN" --help 2>&1)" "--privacy-check"
OUT="$("$BIN" --privacy-check "$TMP/does-not-exist.jpg" 2>&1)"; RC=$?
contains "privacy check: a missing file is explained" "$OUT" "File not found"
check "privacy check: a missing file exits 2" "[[ $RC -eq 2 ]]"
if [[ -f "$PRIVACY_FIXTURE" ]] && command -v python3 >/dev/null 2>&1; then
    OUT="$("$BIN" --privacy-check "$PRIVACY_FIXTURE" 2>&1)"; RC=$?
    contains "privacy check: a photo with GPS can be made clean" "$OUT" "result: clean"
    check "privacy check: a cleanable file exits 0" "[[ $RC -eq 0 ]]"

    # Our own icon has no metadata to carry, so the check passes.
    magick "$PRIVACY_FIXTURE" -resize 256x256 "$TMP/plain-icon.ico" 2>/dev/null
    OUT="$("$BIN" --privacy-check "$TMP/plain-icon.ico" 2>&1)"; RC=$?
    contains "privacy check: our own icon is clean" "$OUT" "result: clean"
    check "privacy check: our own icon exits 0" "[[ $RC -eq 0 ]]"

    # An icon that holds a PNG with EXIF inside: the format cannot be rewritten, so the check
    # must refuse it and leave the file exactly as it was.
    magick "$PRIVACY_FIXTURE" -resize 256x256 "$TMP/payload.png" 2>/dev/null
    python3 - "$TMP/payload.png" "$TMP/smuggled.ico" <<'PY'
import struct, sys
# An ICO whose single image is a PNG payload: the directory entry says 0x0 for 256x256.
png = open(sys.argv[1], 'rb').read()
header = struct.pack('<HHH', 0, 1, 1)
entry = struct.pack('<BBBBHHII', 0, 0, 0, 0, 1, 32, len(png), 22)
open(sys.argv[2], 'wb').write(header + entry + png)
PY
    BEFORE="$(shasum "$TMP/smuggled.ico" | cut -d' ' -f1)"
    OUT="$("$BIN" --privacy-check "$TMP/smuggled.ico" 2>&1)"; RC=$?
    contains "privacy check: the smuggled icon is refused" "$OUT" "refused"
    contains "privacy check: the reason names the GPS" "$OUT" "GPS"
    check "privacy check: the refused file exits 1" "[[ $RC -eq 1 ]]"
    AFTER="$(shasum "$TMP/smuggled.ico" | cut -d' ' -f1)"
    contains "privacy check: the refused file was left alone" "$AFTER" "$BEFORE"
    # How many GPS tags the payload exposes is the fixture's business — one is enough to prove the
    # smuggled payload really carries them, which is what makes the refusal above meaningful.
    GPS_TAGS="$(magick identify -verbose "$TMP/smuggled.ico" 2>/dev/null | grep -c 'exif:GPS')"
    check "privacy check: the smuggled icon really holds the GPS" "[[ $GPS_TAGS -ge 1 ]]"
else
    skip "privacy-check hook (the GPS fixture or python3 is missing)"
fi

echo "▸ 25/25 The bugs the pairing matrix found (and two more)…"

# --- The size limit on a recording was ignored: the row claimed "1mb" on a 2.1 MB file. ---
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=180" \
        -c:a libmp3lame -b:a 192k "$TMP/fix25-big.mp3" 2>/dev/null
    cp "$TMP/fix25-big.mp3" "$TMP/fix25-small+1mb.mp3"
    OUT="$("$BIN" --convert "$TMP/fix25-small+1mb.mp3" 2>&1)"
    contains "audio size cap: the conversion succeeded" "$OUT" "[SUCCESS]"
    contains "audio size cap: the row names the limit" "$OUT" "1mb"
    SIZE="$(wc -c < "$TMP/fix25-small.mp3" | tr -d ' ')"
    check "audio size cap: the file really is under 1 MB" "[[ $SIZE -lt 1048576 ]]"

    # A lossless target cannot be made to fit: it says so instead of pretending.
    cp "$TMP/fix25-big.mp3" "$TMP/fix25-lossless+1mb.flac"
    contains "audio size cap: a lossless target refuses the limit" \
        "$("$BIN" --convert "$TMP/fix25-lossless+1mb.flac" 2>&1)" "lossless"
else
    echo "  … ffmpeg missing, skipping the audio size cap"
fi

# --- .rst, .org and .ipynb were thrown away after a successful conversion. ---
printf '# Heading\n\nA paragraph with a word: RenameConvert.\n' > "$TMP/fix25-note.md"
for T in rst org ipynb; do
    cp "$TMP/fix25-note.md" "$TMP/fix25-out.$T"
    contains "document target: .$T is accepted" "$("$BIN" --convert "$TMP/fix25-out.$T" 2>&1)" "[SUCCESS]"
done
NB="$(python3 -c "import json;d=json.load(open('$TMP/fix25-out.ipynb'));print('yes' if 'nbformat' in d and 'cells' in d else 'no')" 2>/dev/null)"
contains "document target: the notebook really is a notebook" "$NB" "yes"
RST="$(cat "$TMP/fix25-out.rst" 2>/dev/null)"
contains "document target: the .rst file has the words in it" "$RST" "RenameConvert"

# --- A picture has no sound, and a document has no motion: both said so in one sentence. ---
magick -size 80x60 gradient:red-blue "$TMP/fix25-pic.png"
cp "$TMP/fix25-pic.png" "$TMP/fix25-pic.mp3"
OUT="$("$BIN" --convert "$TMP/fix25-pic.mp3" 2>&1)"
contains "picture to sound: refused in plain words" "$OUT" "a picture has no sound"
check "picture to sound: no raw engine error" "[[ \"\$OUT\" != *\"failed with exit code\"* ]]"
check "picture to sound: the original is untouched" "[[ -f '$TMP/fix25-pic.mp3' ]]"

cp "$TMP/fix25-note.md" "$TMP/fix25-note.mp4"
OUT="$("$BIN" --convert "$TMP/fix25-note.mp4" 2>&1)"
contains "document to video: refused in plain words" "$OUT" "it cannot become a .mp4 file"
check "document to video: no raw engine error" "[[ \"\$OUT\" != *\"failed with exit code\"* ]]"

# --- A video can become WebP, HEIC and ICO (FFmpeg has no writer for those three). ---
if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=size=160x120:rate=10:duration=1" \
        -c:v libx264 -pix_fmt yuv420p "$TMP/fix25-clip.mp4" 2>/dev/null
    for T in heic webp ico; do
        cp "$TMP/fix25-clip.mp4" "$TMP/fix25-frame.$T"
        contains "video to picture: .$T works" "$("$BIN" --convert "$TMP/fix25-frame.$T" 2>&1)" "[SUCCESS]"
        SIG="$(file -b "$TMP/fix25-frame.$T" 2>/dev/null)"
        case "$T" in
            heic) contains "video to picture: the .$T bytes are a HEIF picture" "$SIG" "HEIF" ;;
            webp) contains "video to picture: the .$T bytes are a WebP picture" "$SIG" "Web/P" ;;
            ico)  contains "video to picture: the .$T bytes are an icon" "$SIG" "icon" ;;
        esac
    done

    # --- The privacy-check hook understands sound and video now. ---
    OUT="$("$BIN" --privacy-check "$TMP/fix25-clip.mp4" 2>&1)"; RC=$?
    contains "privacy check: a video can be made clean" "$OUT" "result: clean"
    check "privacy check: a video exits 0" "[[ $RC -eq 0 ]]"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=2" \
        -c:a aac -metadata title="Secret Title" -metadata artist="Jane Doe" \
        "$TMP/fix25-song.m4a" 2>/dev/null
    OUT="$("$BIN" --privacy-check "$TMP/fix25-song.m4a" 2>&1)"; RC=$?
    contains "privacy check: a recording can be made clean" "$OUT" "result: clean"
    check "privacy check: a recording exits 0" "[[ $RC -eq 0 ]]"
fi

# --- A renamed legacy .doc was read as plain text and came out as mojibake. ---
printf 'Legacy Word test.\n' > "$TMP/fix25-plain.txt"
if /usr/bin/textutil -convert doc -output "$TMP/fix25-legacy.doc" "$TMP/fix25-plain.txt" 2>/dev/null; then
    cp "$TMP/fix25-legacy.doc" "$TMP/fix25-legacy-renamed.txt"
    contains "legacy Word: a renamed .doc still converts" \
        "$("$BIN" --convert "$TMP/fix25-legacy-renamed.txt" 2>&1)" "[SUCCESS]"
    BODY="$(cat "$TMP/fix25-legacy-renamed.txt" 2>/dev/null)"
    contains "legacy Word: the text is readable, not mojibake" "$BODY" "Legacy Word test"

    # --- A legacy .doc can become a picture. ---
    cp "$TMP/fix25-legacy.doc" "$TMP/fix25-legacy.ico"
    contains "legacy Word: it can become an icon" "$("$BIN" --convert "$TMP/fix25-legacy.ico" 2>&1)" "[SUCCESS]"
    contains "legacy Word: the icon bytes are an icon" "$(file -b "$TMP/fix25-legacy.ico" 2>/dev/null)" "icon"
else
    echo "  … textutil could not make a legacy .doc, skipping"
fi

# --- A document can become an icon (ImageMagick's icon writer refuses anything over 256 px). ---
cp "$TMP/fix25-note.md" "$TMP/fix25-doc.ico"
contains "document to icon: it works" "$("$BIN" --convert "$TMP/fix25-doc.ico" 2>&1)" "[SUCCESS]"
contains "document to icon: the bytes are an icon" "$(file -b "$TMP/fix25-doc.ico" 2>/dev/null)" "icon"

# --- A GIF and a PSD can become a WebM (VP9 wants a full-range pixel format). ---
magick -size 80x60 gradient:red-blue "$TMP/fix25-a.gif"
magick -size 80x60 gradient:red-blue "$TMP/fix25-a.psd"
for S in gif psd; do
    cp "$TMP/fix25-a.$S" "$TMP/fix25-w.$S.webm"
    contains "picture to webm: .$S works" "$("$BIN" --convert "$TMP/fix25-w.$S.webm" 2>&1)" "[SUCCESS]"
    contains "picture to webm: the .$S bytes are a WebM" "$(file -b "$TMP/fix25-w.$S.webm" 2>/dev/null)" "WebM"
done

# --- LaTeX cannot be read by Pandoc: it is refused in plain words, not with an error code. ---
printf '\\documentclass{article}\n\\begin{document}\nHi there.\n\\end{document}\n' > "$TMP/fix25-paper.tex"
cp "$TMP/fix25-paper.tex" "$TMP/fix25-paper.docx"
OUT="$("$BIN" --convert "$TMP/fix25-paper.docx" 2>&1)"
contains "LaTeX: refused in plain words" "$OUT" "cannot be read by RenameConvert"
check "LaTeX: no raw engine error" "[[ \"\$OUT\" != *\"failed with exit code\"* ]]"
# A LaTeX file renamed .md must not be quietly renamed as if it were Markdown.
cp "$TMP/fix25-paper.tex" "$TMP/fix25-paper.md"
contains "LaTeX: a renamed .md is refused, not quietly renamed" \
    "$("$BIN" --convert "$TMP/fix25-paper.md" 2>&1)" "cannot be read by RenameConvert"
# A .tex file stays a .tex file.
cp "$TMP/fix25-paper.tex" "$TMP/fix25-paper2.tex"
contains "LaTeX: a .tex file is left exactly as it is" \
    "$("$BIN" --convert "$TMP/fix25-paper2.tex" 2>&1)" "No conversion needed"

# --- A picture asking for text needs +ocr — and .markdown behaves like .md. ---
cp "$TMP/fix25-pic.png" "$TMP/fix25-ocr.md"
contains "picture to text: .md asks for +ocr" \
    "$("$BIN" --convert "$TMP/fix25-ocr.md" 2>&1)" "+ocr.md"
cp "$TMP/fix25-pic.png" "$TMP/fix25-ocr.markdown"
contains "picture to text: .markdown asks for +ocr too" \
    "$("$BIN" --convert "$TMP/fix25-ocr.markdown" 2>&1)" "+ocr.markdown"
cp "$TMP/fix25-pic.png" "$TMP/fix25-ocr.txt"
contains "picture to text: .txt asks for +ocr" \
    "$("$BIN" --convert "$TMP/fix25-ocr.txt" 2>&1)" "+ocr.txt"

# --- An OCR run that finds no words says so in the row, not "exit code 1". ---
cp "$TMP/fix25-pic.png" "$TMP/fix25-blank+ocr.txt"
OUT="$("$BIN" --convert "$TMP/fix25-blank+ocr.txt" 2>&1)"
contains "ocr: no readable text is explained in the row" "$OUT" "No readable text was found"
check "ocr: no raw engine error in the row" "[[ \"\$OUT\" != *\"failed with exit code\"* ]]"
check "ocr: the original is untouched" "[[ -f '$TMP/fix25-blank+ocr.txt' ]]"

# Remove only what this run put in the Trash; anything already there is left alone.
# Birth time, not modification time: moving a file to the Trash preserves its original mtime, so
# `-newer` would match nothing and the residue would pile up in the user's Trash.
find "$HOME/.Trash" -maxdepth 1 -type f -name '*-original*' -Bnewer "$STAMP" -delete 2>/dev/null
echo "──────────────────────────────"
echo "Passed: $PASS   Failed: $FAIL   Skipped: $SKIP"
if [[ $FAIL -gt 0 ]]; then
    echo "❌ Smoke test failed"
    exit 1
fi
echo "✅ All smoke tests passed"
