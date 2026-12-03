#!/bin/bash
# The full pairing matrix: every source format × every target format.
#
#   ./Tests/matrix_test.sh [fixture-folder]
#
# The fixtures come from `Tests/make_fixtures.sh` (one real file per readable format).
# For every pair the app is asked to convert a copy of the source whose *name* asks for the
# target format — exactly what a user does by renaming a file.
#
# Two outcomes are acceptable, and nothing else is:
#
#   SUCCESS  the output exists, is not empty, and its bytes really are the target format
#            (checked with `file`, independently of the app's own validator).
#   REFUSED  the app explains in plain language why it cannot do it, and the original file is
#            still there, untouched.
#
# Anything else is a failure: a crash, a raw engine error, a "success" with the wrong bytes,
# a lost original, or a leftover temporary file.
#
# Nothing outside this script's own work folder is touched: every test file has a unique
# stem (`p0001`), so the originals this run puts in the Trash can be found and removed by
# that exact name — nothing else in the Trash is touched.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
BIN="$ROOT/.build/release/RenameConvert"
FIX="${1:-${TMPDIR:-/tmp}/renameconvert-fixtures}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rc_matrix.XXXXXX")"
RESULTS="$WORK/results.tsv"
LOG="$WORK/log.txt"

if [[ ! -x "$BIN" ]]; then
    echo "✗ No build at $BIN — run: swift build -c release" >&2
    exit 2
fi
if [[ ! -d "$FIX" ]]; then
    echo "✗ No fixtures in $FIX — run: $HERE/make_fixtures.sh $FIX" >&2
    exit 2
fi

# Every format the app can write.
TARGETS=(jpg png webp heic tiff gif bmp avif ico
         mp4 mov m4v mkv webm avi
         mp3 m4a aac wav flac ogg opus aiff
         md markdown docx odt rtf html epub tex rst org ipynb txt pdf)

# The format the written bytes must have. A pipe-separated list of acceptable `file`
# signatures; empty means "plain text" (checked separately).
expect() {
    case "$1" in
        jpg)  echo "JPEG image data" ;;
        png)  echo "PNG image data" ;;
        webp) echo "Web/P image" ;;
        heic) echo "HEIF Image" ;;
        tiff) echo "TIFF image data" ;;
        gif)  echo "GIF image data" ;;
        bmp)  echo "PC bitmap" ;;
        avif) echo "AVIF Image" ;;
        ico)  echo "MS Windows icon" ;;
        mp4|mov|m4v|m4a) echo "ISO Media" ;;
        mkv)  echo "Matroska" ;;
        webm) echo "WebM" ;;
        avi)  echo "AVI" ;;
        mp3)  echo "MPEG" ;;
        aac)  echo "ADTS" ;;
        wav)  echo "WAVE audio" ;;
        flac) echo "FLAC audio" ;;
        ogg|opus) echo "Ogg data" ;;
        aiff) echo "AIFF" ;;
        docx) echo "Microsoft Word 2007+" ;;
        odt)  echo "OpenDocument" ;;
        epub) echo "EPUB" ;;
        rtf)  echo "Rich Text Format|ASCII text|Unicode text" ;;
        html) echo "HTML|text" ;;
        ipynb) echo "JSON" ;;
        pdf)  echo "PDF document" ;;
        md|markdown|txt|rst|org|tex) echo "__text__" ;;
        *)    echo "" ;;
    esac
}

# Does the written file really have the format its name promises?
format_ok() {
    local target="$1" file="$2" sig desc
    sig="$(expect "$target")"
    desc="$(file -b "$file" 2>/dev/null)"
    if [[ "$sig" == "__text__" ]]; then
        [[ "$desc" == *[Tt]ext* || "$desc" == *script* || "$desc" == *JSON* ]] || return 1
        [[ "$(wc -c < "$file" | tr -d ' ')" -gt 10 ]] || return 1
        return 0
    fi
    # A notebook is checked as JSON: `file` gives up on one whose cells hold a long
    # base64 picture, but the notebook itself is perfectly good.
    if [[ "$target" == "ipynb" ]]; then
        python3 -c "
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
sys.exit(0 if 'nbformat' in d and 'cells' in d else 1)
" "$file" && return 0
        return 1
    fi
    local IFS='|'
    local part
    for part in $sig; do
        [[ "$desc" == *"$part"* ]] && return 0
    done
    return 1
}

# A refusal has to read like a sentence a person can act on — not like a tool crash.
is_plain_refusal() {
    local msg="$1"
    [[ -n "$msg" ]] || return 1
    case "$msg" in
        *"exit code"*|*"stack trace"*|*"nil pointer"*|*"unexpectedly found nil"*|*"signal SIG"*|*"Terminated"*|*"crash"*)
            return 1 ;;
    esac
    # A refusal must not be the raw stderr of a tool.
    case "$msg" in
        *"Conversion failed!"*|*"Error opening"*|*"Invalid data found"*|*"At least one output file must be specified"*|*"Unknown encoder"*)
            return 1 ;;
    esac
    [[ ${#msg} -ge 20 ]]
}

run_pair() {
    local src="$1" tgt="$2" id="$3"
    local work="$WORK/files/$id.$tgt"
    local out code desc size
    mkdir -p "$WORK/files"
    cp "$FIX/$src" "$work" || { echo "COPYFAIL" > "$WORK/$id.out"; return; }

    out="$("$BIN" --convert "$work" 2>&1)"
    code=$?
    desc="$(file -b "$work" 2>/dev/null)"
    size="$(wc -c < "$work" 2>/dev/null | tr -d ' ')"

    local verdict="?" detail=""
    if [[ "$code" == "0" ]]; then
        if [[ "$out" == *"[SUCCESS]"* || "$out" == *"No conversion needed"* ]]; then
            if format_ok "$tgt" "$work"; then
                verdict="success"
            else
                verdict="FAIL"
                detail="success but the bytes are not .$tgt: $desc"
            fi
        else
            verdict="FAIL"
            detail="exit 0 without a success row: $(echo "$out" | head -2 | tr '\n' ' ')"
        fi
    elif [[ "$out" == *"[FAILED]"* ]]; then
        local msg
        msg="$(echo "$out" | sed -n 's/^result: //p' | head -1)"
        if is_plain_refusal "$msg"; then
            verdict="refused"
            detail="$msg"
        else
            verdict="FAIL"
            detail="raw failure instead of a plain refusal: $msg"
        fi
        # A refusal must leave the original exactly where it was.
        if [[ ! -f "$work" ]]; then
            verdict="FAIL"
            detail="$detail | the original is GONE"
        elif [[ "$(wc -c < "$work" | tr -d ' ')" != "$(wc -c < "$FIX/$src" | tr -d ' ')" ]]; then
            verdict="FAIL"
            detail="$detail | the original was changed"
        fi
    else
        verdict="FAIL"
        detail="unexpected exit $code: $(echo "$out" | head -3 | tr '\n' ' ')"
    fi

    printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$src" "$tgt" "$verdict" "$detail" >> "$RESULTS"
    printf '%s %-8s -> %-8s %s\n' "$id" "$src" "$tgt" "$verdict" >> "$LOG"
}

# ---------------------------------------------------------------- run it
: > "$RESULTS"
: > "$LOG"
mkdir -p "$WORK/files"

# macOS ships bash 3.2, so `mapfile` is not available.
SOURCES=()
while IFS= read -r line; do SOURCES+=("$line"); done < <(cd "$FIX" && ls -1 src.* | sed 's/^src\.//' | sort)
echo "Matrix: ${#SOURCES[@]} sources × ${#TARGETS[@]} targets = $(( ${#SOURCES[@]} * ${#TARGETS[@]} )) pairs"
echo "Fixtures: $FIX"
echo "Work: $WORK"

# Speech recognition is replaced by a fixed string so the transcription pairs are
# deterministic and need no permission dialog.
export RENAMECONVERT_SPEECH_FAKE="RenameConvert matrix transcript"

n=0
for src in "${SOURCES[@]}"; do
    for tgt in "${TARGETS[@]}"; do
        n=$((n+1))
        id=$(printf 'p%04d' "$n")
        run_pair "src.$src" "$tgt" "$id" &
        # Four at a time: enough to be quick, gentle enough on the CPU.
        while [[ $(jobs -rp | wc -l | tr -d ' ') -ge 4 ]]; do sleep 0.2; done
    done
done
wait

# A leftover hidden temp file means a pipeline was interrupted. Checked once, at the end,
# so parallel jobs cannot see each other's in-flight temp files.
LEFTOVER="$(find "$WORK/files" -maxdepth 1 -name '.renameconvert-*' -print 2>/dev/null | wc -l | tr -d ' ')"
if [[ "$LEFTOVER" != "0" ]]; then
    printf 'TEMPFAIL\t-\t-\tFAIL\t%s leftover .renameconvert-* temp file(s)\n' "$LEFTOVER" >> "$RESULTS"
fi

# ---------------------------------------------------------------- the report
total=$(wc -l < "$RESULTS" | tr -d ' ')
success=$(awk -F'\t' '$4=="success"' "$RESULTS" | wc -l | tr -d ' ')
refused=$(awk -F'\t' '$4=="refused"' "$RESULTS" | wc -l | tr -d ' ')
failed=$(awk -F'\t' '$4=="FAIL"' "$RESULTS" | wc -l | tr -d ' ')

echo
echo "──────────────────────────────"
echo "Pairs: $total   Converted: $success   Refused: $refused   FAILED: $failed"
if [[ "$failed" != "0" ]]; then
    echo
    echo "Failures:"
    awk -F'\t' '$4=="FAIL" {printf "  %s  %-8s -> %-8s  %s\n", $1, $2, $3, $5}' "$RESULTS"
fi

# ---------------------------------------------------------------- cleanup
# Only this run's originals, found by the unique stem; nothing else in the Trash is touched.
removed=0
for f in "$WORK"/files/*; do
    [[ -e "$f" ]] || continue
    stem="$(basename "$f")"; stem="${stem%%.*}"
    while IFS= read -r -d '' t; do
        rm -f "$t"; removed=$((removed+1))
    done < <(find "$HOME/.Trash" -maxdepth 1 -type f -name "${stem}-original*" -print0 2>/dev/null)
done
echo
echo "Trash: removed $removed originals this run put there."

if [[ "$failed" != "0" ]]; then
    echo "❌ Matrix has failures — details in $RESULTS"
    exit 1
fi
echo "✅ Every pairing either converted correctly or was refused in plain language."

# The conversion tables in docs/CONVERSIONS.md are rebuilt from this run's results,
# so every tick in them is measured rather than typed. Run it here, not by hand.
if [[ -f "$HERE/make_conversion_tables.py" && -f "$ROOT/docs/CONVERSIONS.md" ]]; then
    echo
    python3 "$HERE/make_conversion_tables.py" "$RESULTS" "$ROOT/docs/CONVERSIONS.md"
fi
echo "   (work folder kept for inspection: $WORK)"
