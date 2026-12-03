# Conversion reference

Every source → target pair RenameConvert supports. You never pick a tool: rename the file and the
extension says what to make. Each row below was run for real on macOS (409 one-off checks), so the
ticks are measured, not guessed.

Read a row as: *a file that is a …* renamed to *…* produces the target. `+modifier` support is in
the last section.

---

## 1. Pictures → pictures and PDF (ImageMagick)

Sources: **jpg, png, webp, heic/heif, tiff, gif, bmp, avif, ico, psd**, **svg** (drawn by librsvg), and any **PDF** (page 1).
Targets: **jpg, png, webp, heic, tiff, gif, bmp, avif, ico, pdf**.

| from \ to | jpg | png | webp | heic | tiff | gif | bmp | avif | pdf |
|-----------|-----|-----|------|------|------|-----|-----|------|-----|
| jpg       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| png       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| webp      | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| heic      | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| tiff      | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| gif       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| bmp       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| avif      | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| pdf       | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

Notes: `logo.svg` is rendered by **librsvg** first, because ImageMagick's own SVG reader drops
text; the result then goes through the normal picture pipeline. A **PSD** is flattened (one frame
per layer would otherwise be written as a separate file). An **ICO** is written as a single
256 px icon. `photo.jpg` → `photo.pdf` is a real one-page PDF (not a picture pasted into a page).
A **multi-page TIFF** renamed `.pdf` keeps **every page** (ImageMagick renders each frame, PDFKit
assembles them); for picture targets other than PDF, and for animated GIF, the first frame is used.
Rotation is applied first.
72 pairs.

## 2. Text and documents → documents **and** pictures (macOS text engine / Pandoc → ImageMagick)

Sources: **txt, md, docx, odt, rtf, html, epub, tex**.
Targets: **md, markdown, docx, odt, rtf, html, epub, tex, txt, pdf** — and every picture format
**jpg, png, webp, heic, tiff, gif, bmp, avif**.

| from \ to | md | docx | odt | rtf | html | epub | tex | txt | pdf | jpg | png | webp | heic | tiff | gif | bmp | avif |
|-----------|----|------|-----|-----|------|------|-----|-----|-----|-----|-----|------|------|------|-----|-----|------|
| txt  | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| md   | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| docx | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| odt  | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| rtf  | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| html | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| epub | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| tex  | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

**Fonts survive.** A simple `docx`, `odt`, `rtf` or `html` renamed `.pdf` is printed by macOS with
its own fonts, sizes, alignment and margins. Documents containing pictures, footnotes, equations,
text boxes or headers use Pandoc instead, which keeps that content but substitutes the body font.
The same choice applies to document → picture.

**The one-page rule:** a picture holds one page, so `notes.txt` → `notes.png` only works when the
text fits on one page. If it needs more, the app says exactly how many pages it would take and
suggests `.pdf`, and nothing is changed. 144 pairs.

## 2b. Legacy Word and notebooks

`doc` (OLE, Word 97–2003) is opened by **macOS textutil**, turned into RTF, and then follows the
normal document path: Pandoc for docx/odt/rtf/html/txt/md/rst/org/ipynb, the macOS text engine for
PDF. A `.doc` file renamed `.docx` therefore produces a real Word 2007+ document.

A Jupyter notebook (`ipynb`, JSON with `nbformat`/`cells`) is read by Pandoc directly, so
`notebook.md` produces the notebook's markdown cells. Markdown can also be written **as** `.rst`,
`.org` or `.ipynb` — those are targets, not sources: an `.rst` file renamed `.md` is plain text by
then, and there is nothing left to tell it apart from Markdown.

## 3. PDF → text and documents (PDFKit, in-process)

A PDF with a text layer becomes **txt, md, markdown, docx, odt, rtf, html, epub, tex**, and any
picture format (first page, ImageMagick). 18 pairs.

A **scanned** PDF (pictures of text, no text layer) is refused with a plain line —
"That PDF has no text in it — most likely scanned pages". Reading it would need OCR; that is the
obvious next feature, not a hidden bug.

## 4. Photos → documents (Pandoc embeds the picture)

Any picture becomes **docx, odt, rtf, html, epub, tex** with the image embedded on the page.
`.md`/`.txt` are *not* in this list on purpose: for text out of a photo, use `+ocr`.

## 5. Video (FFmpeg)

Sources: **mp4, mov, m4v, mkv, webm, avi, wmv, flv, ts**, and animated **gif**.
Targets: **mp4, mov, m4v, mkv, webm, avi** (video), **mp3, m4a, aac, wav, flac, ogg, opus, aiff** (strip
the picture), **jpg, png** (the first frame, i.e. a thumbnail), **gif** (animated, 10 fps, with a
palette pass so the colours survive). 96 pairs.

## 6. Audio (FFmpeg)

Sources: **mp3, m4a, aac, wav, flac, ogg, opus, aiff** → the same list. 64 pairs. (`.ogg` is written as Ogg Opus, because this FFmpeg has no Vorbis encoder. `.aiff` and
`.aif` are the same format and are written as 16-bit PCM.)

---

## Modifiers (add after a `+`, before the dot)

| modifier | what it does | works on |
|----------|--------------|----------|
| `+min` | strip metadata and compress hard (audio: 96 kbps) | pictures, audio |
| `+NN` (1–100) | JPEG/WebP quality, e.g. `photo+80.jpg` | pictures |
| `+ocr` | read the text in a picture into `.txt`/`.md` | pictures → text |
| `+mute` | drop the sound track | video |
| `+5mb`, `+500kb`, `+1.5gb` | keep the file under that size | video |
| `+480p` (144–2160) | scale the video down to that height | video |
| `+force` | with a video height, allow scaling up (adds no detail) | video |
| `+1200px` | fit the longest side to 1200 px, never enlarging | pictures |
| `+2mb`, `+300kb` | keep the picture under that size (quality first, then pixels) | pictures |
| `+privacy` | remove GPS, camera and author details — keep exposure, lens and orientation | .jpg, .png, .tiff, .heic |
| `+128kbps` (8–320) | lossy audio bitrate | MP3, M4A, AAC, OGG, OPUS |
| `+50%` | scale both sides by 50% | pictures |
| `+keep` | leave the original next to the new file (clean name when the format changes) | everything |

### The same modifiers on a folder

A folder renamed with picture modifiers applies them to every picture directly inside it:
`holiday+1200px` resizes each photo; `delivery+privacy` cleans each one. The folder returns to its
clean name when that name is free. Non-pictures and files that already carry modifiers are left
alone; subfolders are never entered; at most 100 files are processed. Only the picture modifiers
(`min`, `privacy`, a quality number, `px`, `%`, `kb`, `mb`) are accepted in a folder name — a
format name such as `+jpg` is refused because a folder holds mixed kinds.

### A modifier that does not fit is refused

The name is the instruction, so a modifier the file cannot honour is an error, not a no-op:
`+1080p` on a photo (a video height) names `+1200px`; `+1200px` on a video names `+720p`; `+mute`
on a picture says it has no sound; `+privacyy` is answered with "Did you mean +privacy?". The file
is left completely untouched. `+ocr` on a picture that is not becoming `.txt`/`.md` explains the
name to use instead.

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

| pair | reason |
|------|--------|
| sound → picture | a sound file has no picture in it |
| video / sound → document | same: no text to give |
| picture / document → video | making video from stills is a different app |
| spreadsheet (.xlsx) → anything | needs a spreadsheet renderer; the app says so and changes nothing |
| presentation (.pptx) → anything | same: needs PowerPoint, Keynote or LibreOffice |
| photo → `.md` / `.txt` without `+ocr` | the app tells you to add `+ocr` — that is the text route |

## Totals

480+ usable source→target pairs, plus 10 modifiers. All of it runs on this Mac with the four tools
already installed (ImageMagick, FFmpeg, Pandoc, Tectonic), plus librsvg for SVG drawings.
