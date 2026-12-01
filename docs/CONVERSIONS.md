# Conversion reference

Every source → target pair RenameConvert supports. You never pick a tool: rename the file and the
extension says what to make. Each row below was run for real on macOS (409 one-off checks), so the
ticks are measured, not guessed.

Read a row as: *a file that is a …* renamed to *…* produces the target. `+modifier` support is in
the last section.

---

## 1. Pictures → pictures and PDF (ImageMagick)

Sources: **jpg, png, webp, heic/heif, tiff, gif, bmp, avif**, and any **PDF** (page 1).
Targets: **jpg, png, webp, heic, tiff, gif, bmp, avif, pdf**.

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

Notes: `photo.jpg` → `photo.pdf` is a real one-page PDF (not a picture pasted into a page).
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

Sources: **mp4, mov, m4v, mkv, webm, avi**.
Targets: **mp4, mov, m4v, mkv, webm, avi** (video), **mp3, m4a, aac, wav, flac, ogg** (strip the
picture), **jpg, png** (the first frame, i.e. a thumbnail). 84 pairs.

## 6. Audio (FFmpeg)

Sources: **mp3, m4a, aac, wav, flac, ogg** → **mp3, m4a, aac, wav, flac, ogg**. 36 pairs.
(`.ogg` is written as Ogg Opus, because this FFmpeg has no Vorbis encoder.)

---

## Modifiers (add after a `+`, before the dot)

| modifier | what it does | works on |
|----------|--------------|----------|
| `+min` | strip metadata and compress hard | pictures |
| `+NN` (1–100) | JPEG/WebP quality, e.g. `photo+80.jpg` | pictures |
| `+ocr` | read the text in a picture into `.txt`/`.md` | pictures → text |
| `+mute` | drop the sound track | video |
| `+5mb`, `+500kb`, `+1.5gb` | keep the file under that size | video |
| `+720p`, `+1080p` | scale to that height | video |
| `+keep` | leave the original next to the new file (clean name when the format changes) | everything |

## Still not possible (and why)

| pair | reason |
|------|--------|
| sound → picture | a sound file has no picture in it |
| video / sound → document | same: no text to give |
| picture / document → video | making video from stills is a different app |
| scanned PDF → text | needs OCR of PDF pages (next candidate feature) |
| photo → `.md` / `.txt` without `+ocr` | the app tells you to add `+ocr` — that is the text route |

## Totals

360 usable source→target pairs, plus 7 modifiers. All of it runs on this Mac with the four tools
already installed (ImageMagick, FFmpeg, Pandoc, Tectonic).
