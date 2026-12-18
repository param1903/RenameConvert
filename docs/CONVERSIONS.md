# Conversion reference

Every source → target pair RenameConvert supports. You never pick a tool: rename the file and the
extension says what to make.

Everything in this file was **run for real on macOS** by `Tests/matrix_test.sh`, which builds one
genuine file per readable format and converts every source into every target the app can write —
1,548 pairs. Each result is checked against the **bytes** that came out (`file`, or a JSON parse for
a notebook), not against the app's own verdict, so a "success" that produced the wrong container is
a failure. A pair that cannot work has to be *refused in plain language*, with the original left
untouched; a raw engine error counts as a failure too.

Read a row as: *a file that is a …* renamed to *…* produces the target.

- **✓** — it converts.
- **·** — the file already is that format, so the app only renames it (nothing to re-encode).
- **—** — it cannot work, and the row says why. The reason is in the last section.

---

## 1. Pictures → pictures and PDF

Sources: **jpg, png, webp, heic/heif, tiff, gif, bmp, avif, ico, psd**, **svg** (drawn by librsvg),
and any **PDF**.
Targets: **jpg, png, webp, heic, tiff, gif, bmp, avif, ico, pdf**.

| from \ to | jpg | png | webp | heic | tiff | gif | bmp | avif | ico | pdf |
|---|---|---|---|---|---|---|---|---|---|---|
| jpg       | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| png       | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| webp      | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| heic      | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| tiff      | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ |
| gif       | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ |
| bmp       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ |
| avif      | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ |
| ico       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ |
| svg       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| psd       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| pdf       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · |

Notes: `logo.svg` is rendered by **librsvg** first, because ImageMagick's own SVG reader drops text;
the result then goes through the normal picture pipeline. A **PSD** is flattened (one frame per
layer would otherwise be written as a separate file). An **ICO** is written as a single icon that
fits inside 256 × 256 — ImageMagick's icon writer refuses anything larger.
`photo.jpg` → `photo.pdf` is a real one-page PDF (not a picture pasted into a page). A **multi-page
TIFF** renamed `.pdf` keeps **every page** (ImageMagick renders each frame, PDFKit assembles them);
for picture targets other than PDF, and for animated GIF, the first frame is used. Rotation is
applied first.

## 2. Text and documents → documents **and** pictures

Sources: **txt, md, markdown, docx, odt, rtf, html, epub, rst, org, ipynb**, **doc** (legacy Word)
and any **PDF** (text layer).
Targets: **md, markdown, docx, odt, rtf, html, epub, tex, rst, org, ipynb, txt, pdf** — and every
picture format **jpg, png, webp, heic, tiff, gif, bmp, avif, ico**.

| from \ to | md | markdown | docx | odt | rtf | html | epub | tex | rst | org | ipynb | txt | pdf | jpg | png | webp | heic | tiff | gif | bmp | avif | ico |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| txt       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| md        | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| markdown  | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| docx      | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| odt       | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| rtf       | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| html      | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| epub      | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| rst       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| org       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| ipynb     | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| doc       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| pdf       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | · | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

**Fonts survive.** A simple `docx`, `odt`, `rtf` or `html` renamed `.pdf` is printed by macOS with
its own fonts, sizes, alignment and margins. Documents containing pictures, footnotes, equations,
text boxes or headers use Pandoc instead, which keeps that content but substitutes the body font.
The same choice applies to document → picture.

**The one-page rule:** a picture holds one page, so `notes.txt` → `notes.png` only works when the
text fits on one page. If it needs more, the app says exactly how many pages it would take and
suggests `.pdf`, and nothing is changed.

**LaTeX is a target, not a source.** Pandoc cannot *read* LaTeX, so a `.tex` file can only be
written. A LaTeX file renamed to anything else — even `.md` — is refused in one plain sentence
rather than being quietly renamed as if it were Markdown, and a LaTeX file renamed `.tex` is left
exactly as it is.

## 2b. Legacy Word

`doc` (OLE, Word 97–2003) is opened by **macOS textutil**, turned into RTF, and then follows the
normal document path: Pandoc for the document formats, the macOS text engine for PDF, and — for a
picture — the macOS text engine prints it as a PDF and ImageMagick renders that page. A `.doc` file
renamed `.docx` therefore produces a real Word 2007+ document.

`textutil` reads a file by its **name**, so the engine works on a copy under its real name: a
renamed `.doc` (`report.txt`, say) is still read as a Word file, not as plain text.

## 3. PDF → text and documents

A PDF with a text layer becomes **txt, md, markdown, docx, odt, rtf, html, epub, tex, rst, org,
ipynb**, and any picture format (ImageMagick) — for a PDF or document the Convert chooser
and a plain rename ask first: which pages (first page, every page, or specific pages such
as `8–15, 20`) and which resolution (72, 150, 200, 300 default, or 600 dpi), showing the
pixel size and an approximate final size. Several pages land in a folder named after the
file; one page is the single picture. When `+keep` or the Settings keep option is already
on, the window's keep-original tick is set and locked; otherwise it defaults to off and
the original goes to the Trash as before. The window is only shown when the target is a
picture — PDF → text, document → PDF and picture → picture conversions never ask.

A **scanned** PDF (pictures of text, no text layer) is read page by page with **Apple Vision**, and
the text it finds goes through the same document path — so a scan becomes `.txt`, `.docx`, `.pdf`
and the rest, not only plain text.

## 4. Photos → documents (Pandoc embeds the picture)

Any picture becomes **docx, odt, rtf, html, epub, tex, rst, org, ipynb, pdf** with the image
embedded on the page. `.md`/`.txt`/`.markdown` are *not* in this list on purpose: for text out of
a photo, use `+ocr`.

## 5. Video (FFmpeg)

Sources: **mp4, mov, m4v, mkv, webm, avi, wmv, flv, ts, m2ts**, and animated **gif**.
Targets: **mp4, mov, m4v, mkv, webm, avi** (video), **mp3, m4a, aac, wav, flac, ogg, opus, aiff**
(strip the picture), **every picture format** (the first frame, i.e. a thumbnail), and **gif**
(animated, 10 fps, with a palette pass so the colours survive).

A frame is taken by FFmpeg; WebP, HEIC and ICO have no FFmpeg writer, so the frame is taken as a
PNG and ImageMagick writes the picture.

Renaming within **MP4 / MOV / M4V** is a lossless remux (`-c copy`): the picture, sound and
subtitles are copied and the container brand is rewritten, so `.mov` → `.mp4` is a real MP4. A
stream the target cannot hold (ProRes in MP4) is refused in plain words.

**WMV, FLV, TS and M2TS can be read but never written** — the app does not produce them.

## 6. Audio (FFmpeg)

Sources: **mp3, m4a, aac, wav, flac, ogg, opus, aiff** → the same list. (`.ogg` is written as Ogg
Opus, because this FFmpeg has no Vorbis encoder. `.aiff` and `.aif` are the same format and are
written as 16-bit PCM.)

## 7. Speech → text (Apple Speech, in-process, on this Mac)

Sources: any recording the app can read, and any video with a soundtrack. Targets: **txt, md,
markdown**.

    speech.m4a  →  speech.txt      # "rename talk.m4a to talk.txt"
    voice+transcribe.m4a → voice.txt
    clip.mp4    →  clip.txt        # the soundtrack

Recognition is **forced on-device** (`requiresOnDeviceRecognition = true`): a language whose model
is not installed on the Mac is refused with where to get it, never sent to Apple. The first use
asks once for permission (System Settings → Privacy & Security → Speech Recognition), and the
permission can also be asked for up front in **Settings → Tools → Apple Speech → "Allow speech…"** —
the app's own words first, then macOS's one-time prompt; "Not now" backs out with nothing changed.
Long recordings are accumulated stretch by stretch, so a three-minute file is not reduced to its last
minute. One recognition runs at a time; a batch is queued. A recording with no speech fails with
"No speech was found" rather than writing an empty file. Check what is available with
`RenameConvert --speech` and `RenameConvert --speech languages`.

macOS can only show that prompt when *macOS* started the app. A copy started from a Terminal
window is attributed to Terminal, so macOS would close the app instead of asking; the app notices
and says so rather than trying.

---

## Modifiers (add after a `+`, before the dot)

| modifier | what it does | works on |
|----------|--------------|----------|
| `+min` | pictures: strip metadata and compress hard (quality 78). Audio: one step down a bitrate ladder (96 → 80 → 64 → 48 → 32), never larger. Video: at most half the file size, never larger | pictures, audio, video — not WAV, FLAC or AIFF, which say so |
| `+NN` (1–100) | JPEG/WebP quality, e.g. `photo+80.jpg` | pictures |
| `+50%` | scale both sides by 50% | pictures |
| `+1200px` | fit the longest side to 1200 px, never enlarging | pictures |
| `+2mb`, `+300kb`, `+1.5gb` | keep the file under that size — a picture loses quality then pixels, a recording gets a lower bitrate, a film is re-encoded to fit | pictures, audio, video |
| `+480p` (144–2160) | scale the video down to that height | video |
| `+force` | with a video height, allow scaling up (adds no detail) | video |
| `+mute` | drop the sound track | video |
| `+128kbps` or `+128k` (8–320) | lossy audio bitrate | MP3, M4A, AAC, OGG, OPUS |
| `+ocr` | read the text in a picture into `.txt`/`.md` | pictures → text |
| `+transcribe` | turn a recording or a video's sound into text (the `.txt` name alone already does this) | audio, video |
| `+privacy` | pictures: remove GPS, camera and author details, keep exposure. Documents: remove author, company, software and embedded-picture details. Sound and video: remove every tag | every picture target (.bmp/.ico have none to remove, so they are only checked); .pdf, .docx, .odt, .epub, .rtf, .html and any plain-text target; every sound and video target |
| `+keep` | leave the original next to the new file (clean name when the format changes) | everything |

### The same modifiers on a folder

A folder renamed with picture modifiers applies them to every picture directly inside it:
`holiday+1200px` resizes each photo; `delivery+privacy` cleans each one. The folder returns to its
clean name when that name is free. Non-pictures and files that already carry modifiers are left
alone; subfolders are never entered; at most 100 files are processed. Only the picture modifiers
(`min`, `privacy`, a quality number, `px`, `%`, `kb`, `mb`, `gb`) are accepted in a folder name, at
most four of them — a format name such as `+jpg` is refused because a folder holds mixed kinds.

### A modifier that does not fit is refused

The name is the instruction, so a modifier the file cannot honour is an error, not a no-op:
`+1080p` on a photo (a video height) names `+1200px`; `+1200px` on a video names `+720p`; `+mute`
on a picture says it has no sound; `+privacyy` is answered with "Did you mean +privacy?". The file
is left completely untouched. `+ocr` on a picture that is not becoming `.txt`/`.md` explains the
name to use instead.

### Document privacy

`+privacy` removes the author, company, title, dates and software fields, and the details inside any
picture the document carries:

| format | what is removed |
|--------|-----------------|
| pdf | the Info dictionary (author, creator, producer, dates), the XMP stream, any other copy of those keys wherever a dictionary holds one, an inline `/PieceInfo`, page thumbnails, the file `/ID`, an unreferenced XMP packet, EXIF/IPTC in embedded JPEGs |
| docx | `docProps/` (author, company, software), comment and tracked-change authors, `w:attachedTemplate` and `file:` relationship targets, EXIF in `word/media/` |
| odt | `meta.xml`, `settings.xml` (a printer name can live there), `Thumbnails/`, tracked-change authors in `content.xml`, EXIF in `Pictures/` |
| epub | `dc:creator`, `dc:contributor`, `dc:date`, iTunes/Calibre leftovers, EXIF in the book's pictures |
| rtf | the `{\info ...}` group, the revision-author table and the template path |
| html | `<meta>` tags naming the author or the generator, and a "saved from url" comment |

Pictures whose format macOS cannot rewrite are cleaned through their container instead:
WebP (`EXIF`/`XMP` chunks renamed and zeroed, `VP8X` flags cleared), AVIF (the `Exif` item's bytes
zeroed and its type unlabelled, so no profile is reported) and GIF (XMP block and comment
extensions emptied). Pixels stay byte-identical; the suite compares them. BMP and ICO have no
metadata fields at all (a header of sizes and colour info, then pixels), so a conversion to one is
accepted and only *checked* with ImageIO — nothing is rewritten. A BMP's optional colour profile is
not identity information and is kept.

The PDF rewrite keeps the file's byte length: metadata objects become `null`, their references and
values become spaces, so every cross-reference offset stays valid and the old bytes are gone from
the file rather than merely unreferenced. A cleaned PDF is reopened with PDFKit, and a repacked
package is checked with `unzip -t`, before it replaces the original. ZIP-backed documents are
unpacked, edited and repacked with the `mimetype` still first for ODF and EPUB, then checked with
`unzip -t` before they replace the original.

A same-format `report+privacy.pdf` is not a conversion at all: the file is copied and its
properties removed. A document that becomes plain text is accepted — the text itself is the whole
document and carries no hidden properties — while a plain-text file renamed to another plain-text
format with `+privacy` says there is nothing to remove.

### Sound and video privacy

`clip+privacy.mp4` and `song+privacy.mp3` remove the tags a recording carries — the title, the
artist, the comment, the copyright, the date and the location a phone writes — and keep the
picture and the sound **exactly as they were**. FFmpeg copies the streams (`-map 0 -c copy`) and
drops every tag (`-map_metadata -1`, also for the streams) while refusing to sign the file with
its own name (`-fflags +bitexact`), so no `©nam`, `©ART`, `©cmt`, `©too` or ID3 frame is left.

The copy is only possible when the target can hold the source's streams, so the same kind of file
(or another ISO-BMFF container) is copied and anything else is converted with the tags dropped.
Either way the result is clean; the row says which happened ("tags dropped, streams unchanged" or
"tags dropped, streams re-encoded"). A size limit (`+5mb`) or a height (`+720p`) needs a
re-encode, so the row says the streams were re-encoded — the promise about the metadata still
holds.

What cannot be removed is the name of the encoder *inside* the bitstream: the `avcC` box of an
H.264 track, the LAME header of an MP3 frame, and Matroska's fixed "writing application" field.
Those name the software, not the person, and they cannot be changed without re-encoding the
picture or the sound.

A video that becomes a picture is cleaned too: `clip+privacy.jpg` gives the first frame with no
camera details.

`--privacy-check <file>` answers whether a file can be made clean. It works on a copy, so the
file itself is never touched; the answer is `clean` or `refused` with the reason. It covers
pictures, documents, recordings and video.

### Your own shortcuts (local only)

Settings → Formats holds a short text list. Built in:

| Shortcut | Expands to |
|----------|-----------|
| `web-ready` | `+1200px` |
| `share` | `+1200px+privacy` |
| `email` | `+2mb` |
| `podcast` | `+128kbps` |

`photo+share.jpg` is expanded to `photo+1200px+privacy.jpg` before any rule runs; the same works in
a folder name. Lines can be edited, deleted or added; **Restore defaults** brings the built-ins
back, and a line that cannot be used is reported with its reason. Shortcuts are stored in the app's
own settings on this Mac, cannot shadow a real modifier or a format name, and are not synced or
shared. `RenameConvert --presets` shows the active list, `--presets defaults` the built-ins.

## Still not possible (and why)

Every one of these is refused with a plain sentence, and the original is left untouched.

| pair | reason |
|------|--------|
| sound → picture | a sound file has no picture in it |
| video / sound → a document | a recording is not a document — rename it to `.txt` first: that is the speech-to-text route |
| picture → sound | a picture has no sound to convert |
| document → video or sound | a document has no motion and no sound |
| LaTeX → anything | Pandoc cannot read LaTeX, so a `.tex` file can only be written |
| `+privacy` on a spreadsheet or presentation | the format is not supported at all, so nothing is claimed about it |
| photo → `.md` / `.txt` without `+ocr` | the app tells you to add `+ocr` — that is the text route |
| spreadsheet (.xlsx) → anything | needs a spreadsheet renderer; the app says so and changes nothing |
| presentation (.pptx) → anything | same: needs PowerPoint, Keynote or LibreOffice |
| zip archive → anything | unzip it first, then rename the file inside |

A **picture** *can* become a video — one frame — because FFmpeg will do it; a document cannot,
because there is nothing to film.

## Totals

**1,548 pairs** are exercised by `Tests/matrix_test.sh` — every source format this app can read,
against every target format it can write:

| source | pairs | converted | refused in plain language |
|--------|-------|-----------|---------------------------|
| pictures (jpg, png, webp, heic, tiff, gif, bmp, avif, ico, svg, psd) | 396 | 269 | 127 |
| documents and text (md, markdown, txt, docx, odt, rtf, html, epub, rst, org, ipynb, tex, pdf, doc) | 504 | 391 | 113 |
| video (mp4, mov, m4v, mkv, webm, avi, wmv, flv, ts, m2ts) | 360 | 260 | 100 |
| audio (mp3, m4a, aac, wav, flac, ogg, opus, aiff) | 288 | 136 | 152 |
| **total** | **1,548** | **1056** | **492** |

36 of the 1,056 "converted" results are a same-format rename — the file already was that format, so
the app only renames it. The other 1,020 are real conversions.

All of it runs on this Mac with the six tools already installed (ImageMagick, FFmpeg, Pandoc,
Tectonic, librsvg, Ghostscript), plus the macOS frameworks (Vision for OCR, Speech for
transcription, PDFKit for PDF, ImageIO for privacy, AppKit for printing a document).
