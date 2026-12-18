<div align="center">

<img src="docs/icon.png" width="128" alt="RenameConvert icon">

# RenameConvert

**Change the extension. Get the file.**

A menu bar utility for macOS that converts files the moment you rename them,
using the tools already on your Mac.

![The RenameConvert popover](docs/popover.png)

macOS 14+ · Apple Silicon · Swift & SwiftUI · no third-party dependencies

[Website](https://param1903.github.io/RenameConvert/) · [Changelog](CHANGELOG.md) · [Releases](https://github.com/param1903/RenameConvert/releases) · [MIT License](LICENSE)

</div>

---

## Why

Every day, files arrive in the wrong format. A photo that should be a JPEG.
A video that should be smaller. A scan that should be searchable text. The
usual cure is a website, an upload, a download, an email to yourself — or a
trip through a converter app that wants an account.

RenameConvert removes the trip. It watches the folders you choose. When you
change a file's extension, it does the conversion for you and puts the
original in the Trash, untouched and recoverable.

## How it works

Rename a file in a watched folder:

```
photo.heic        →  photo.jpg        convert, and trash the HEIC
photo.jpg         →  photo+min.jpg    shrink it hard, clean the name
clip.mov          →  clip.mp4         real MP4 (streams copied, not re-encoded)
song.wav          →  song.mp3         compress the audio
notes.txt         →  notes.pdf        typeset it
invoice.pdf       →  invoice.md       pull the text out
scan.png          →  scan+ocr.txt     read the text in the picture
```

The extension is the instruction. You never pick an engine, and no menu has to
be opened. The app reads the file's **actual bytes**, not the name it currently
carries, so a `.png` that is really a scan, a video frame, or a page of text is
handled correctly each time.

### A whole folder at once

Rename a **folder** with picture modifiers and the app applies them to every
picture inside it:

```
holiday         →  holiday+1200px      every photo fitted to 1200 px
delivery        →  delivery+privacy   GPS and camera details removed
archive         →  archive+min         everything shrunk and cleaned
```

The pictures are converted, their originals go to the Trash, and the folder is
renamed back to its clean name (`holiday`) when that name is free. Files that
are not pictures are left alone, as are files whose names already carry their
own modifiers. A folder is never searched recursively: only the files directly
inside it are touched. Up to 100 files per folder are processed, and the row says
how many were skipped.

Folder modifiers describe a **picture**, so only picture modifiers are accepted:
`+min`, `+privacy`, a quality number (`+80`), a size (`+1200px`, `+50%`,
`+300kb`, `+2mb`). A format name such as `holiday+jpg` is refused — a folder
holds mixed kinds, and one extension cannot be right for all of them.

### Try it with demo files

The disk image includes a **Try RenameConvert** folder with a small set of sample files — a HEIC photo, a scanned invoice, a short clip, a song, a Markdown note, and a spoken voice memo — generated on the spot, nothing downloaded. Copy them into a watched folder and rename them: `holiday.heic` → `holiday.jpg`, `invoice-scan.png` → `invoice-scan+ocr.txt`, `clip.mov` → `clip+mute.mp4`, `voice-note.m4a` → `voice-note.txt`. You can regenerate them any time from a checkout:

```bash
./Scripts/make_demo_files.sh [folder]   # default: ~/Desktop/Try RenameConvert
```

## Install

### Download

1. Get the latest `RenameConvert-<version>.dmg` from
   [Releases](https://github.com/param1903/RenameConvert/releases/latest).
2. Open it and drag **RenameConvert.app** onto the **Applications** shortcut in the
   same window. (The release also carries the full source, as "Source code (zip)" and
   "Source code (tar.gz)", if you would rather build it yourself.)
3. The app is signed locally, not notarised by Apple. On first launch, if macOS
   objects, open **System Settings → Privacy & Security** and choose
   **Open Anyway**, or run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/RenameConvert.app
   ```

4. The icon appears in the menu bar — there is no Dock icon, by design. To keep it
   there after a restart, tick **Open RenameConvert when I log in** in Settings.

On first launch, macOS may ask for permission to read the folders you watch.
Allow it; clicking **Settings → Folders** shows exactly which folders are being
watched.

### Engines

RenameConvert is the brain; the actual work is done by six well-known tools.
**Settings → Tools** shows which are present and can install any missing one
with a single click (Homebrew required).

| Tool | Used for | Install |
|------|----------|---------|
| ImageMagick | pictures, PDF pages | `brew install imagemagick` |
| FFmpeg | video, audio | `brew install ffmpeg` |
| Pandoc | documents | `brew install pandoc` |
| Tectonic | PDF for Markdown, plain text and documents with pictures or footnotes | `brew install tectonic` |
| librsvg | SVG drawings (logos, icons) | `brew install librsvg` |
| Ghostscript | PDF pages (used by ImageMagick) | `brew install ghostscript` |

Four more engines are built into macOS and need no download at all: **PDFKit**
(pages), the **macOS text engine** (printing a Word file as a PDF),
**Apple Vision** (reading text out of a picture) and **Apple Speech**
(transcribing a recording). A simple Word, OpenDocument, RTF or HTML file
becomes a PDF through the macOS text engine, so it needs no Tectonic at all.

Converted output is never produced by a web service; nothing leaves the Mac.

### From source

Xcode is not required — only the Command Line Tools.

```bash
git clone git@github.com:param1903/RenameConvert.git
cd RenameConvert
./build_app.sh --install
```

`swift build` alone produces a CLI binary; `build_app.sh` assembles and signs the
`.app` bundle.

## What it can convert

You never pick a tool. Rename the file so its **extension** and any `+modifiers` say what you
want; the bytes decide how it is done.

### Pictures

| Source | Can become |
|--------|-----------|
| jpg, png, webp, heic, tiff, gif, bmp, avif, ico | any picture format, or a PDF |
| svg (logo, icon) | png, jpg, webp, heic, tiff, gif, bmp, avif, ico, PDF — drawn by librsvg |
| psd (Photoshop) | any picture format, or a PDF — layers flattened |
| video (mp4, mov, m4v, mkv, webm, avi, wmv, flv, ts, m2ts) | any picture format — the first frame |
| any PDF | any picture format — choose pages and resolution (300 dpi default) |

A video's first frame is taken by FFmpeg; WebP, HEIC and ICO have no FFmpeg
writer, so the frame is taken as a PNG and ImageMagick writes the picture.

For a PDF or a document (docx, odt, rtf, html, epub, md, txt, rst, org, ipynb, legacy
doc) becoming a picture, renaming it to a picture format — or picking a picture format
in **Convert…** — asks before anything is converted: which pages (the first page, every
page, or specific pages typed as `8–15, 20`) and at what resolution (72, 150, 200, **300
by default**, or 600 dpi), with the resulting pixel size and an approximate final file
size shown. One page becomes the single picture; several pages land in a folder named
after the file (`report/page-08.jpg` …). The same window can keep the original file
beside the pictures instead of moving it to the Trash; when the name carries `+keep` or
the Settings “Keep original files” option is on, that tick is already set and locked.
Unticked, the usual Trash-and-Undo behaviour applies. The question appears only when the
target is a picture: PDF → text, document → PDF and picture → picture never ask.

### Documents

| Source | Can become |
|--------|-----------|
| docx, odt, rtf, html, epub, md, markdown, txt, rst, org, ipynb | any of those, or a PDF |
| pdf with a text layer | txt, md, markdown, docx, odt, rtf, html, epub, tex, rst, org, ipynb, and any picture format |
| pdf that is a scan | the same targets — the pages are rendered and read with Apple Vision |
| doc (legacy Word, pre-2007) | docx, odt, rtf, html, epub, txt, md, rst, org, ipynb, PDF |
| a photo | docx, odt, rtf, html, epub, tex, rst, org, ipynb, PDF — the picture is embedded |
| text or a document | png, jpg, webp, heic, tiff, gif, bmp, avif, ico — choose pages and resolution (300 dpi default) |

A photo cannot become a **`.md`**, **`.markdown`** or **`.txt`** file by itself: those are text, and
the picture has no text to give. The app says so and points at `+ocr` — `scan+ocr.txt` reads the
words out of the picture with Apple Vision instead. OCR detects the language automatically
(33 languages on the machine this was measured on, including Hindi and Marathi);
see [docs/LANGUAGES.md](docs/LANGUAGES.md).

**LaTeX is a target, not a source.** Pandoc cannot *read* LaTeX, so a `.tex` file can only be
written. A LaTeX file renamed to anything else — even `.md` — is refused in one plain sentence
rather than being quietly renamed as if it were Markdown.

### Video and audio

| Source | Can become |
|--------|-----------|
| mp4, mov, m4v, mkv, webm, avi, wmv, flv, ts, m2ts | mp4, mov, m4v, mkv, webm, avi; mp3, m4a, aac, wav, flac, ogg, opus, aiff; any picture format (the first frame); animated gif |
| gif (animated) | mp4, mov, m4v, mkv, webm, avi, and any picture format |
| mp3, m4a, aac, wav, flac, ogg, opus, aiff | any of those |
| a recording, or a video's soundtrack | txt, md — speech to text, on this Mac |

A rename inside the **MP4 / MOV / M4V** family is a **lossless container change**: the streams are
copied and the file is rewritten with the brand the new name asks for, so a `.mov` renamed `.mp4`
really becomes an MP4 (and an MP4 renamed `.mov` really becomes QuickTime). If the streams cannot
live in the target — ProRes video in an MP4, for example — the app refuses in one sentence instead
of producing a mislabelled file.

WMV, FLV, TS and M2TS can be **read** but never written — the app does not
produce them.

**Deliberately not supported:** camera RAW (DNG/CR2/NEF), Apple Pages/Keynote/Numbers,
Excel and PowerPoint files (XLSX/PPTX), archives (ZIP/RAR/7z), fonts and 3D models. Each needs
another engine, and a rename is the wrong gesture for them. A plain **CSV is text**, so it
converts like any other text file; only a real spreadsheet container is refused.

A picture cannot become a sound file — there is no sound in it to convert — and a document cannot
become a film. Both are refused in one plain sentence instead of an engine error.

A simple Word, OpenDocument, RTF or HTML document renamed `.pdf` is printed by **macOS itself**,
so its fonts, sizes, alignment and margins survive. Documents with pictures, footnotes, equations
or headers go through Pandoc instead. A **multi-page TIFF** becomes a **multi-page PDF** (every
page kept); other picture targets use the first frame. A **scanned PDF** is read page by page
with Apple Vision. **1,548 source → target pairs** are tested on a real Mac: 952 of them convert
and the other 596 are refused in plain language with the original untouched. The full grid is in
[`docs/CONVERSIONS.md`](docs/CONVERSIONS.md).

### Speech to text

Rename a recording so it ends in `.txt` (or `.md`, `.markdown`) and it becomes the words that were
said:

```bash
speech.m4a  →  speech.txt      # "speech.m4a renamed speech.txt"
voice+transcribe.m4a → voice.txt
clip.mp4    →  clip.txt        # a video's soundtrack
```

It uses **Apple Speech**, on this Mac: nothing is uploaded, and no model is downloaded by the app.
The first recording asks for permission once (System Settings → Privacy & Security → Speech
Recognition); until it is granted, the row says so and nothing is written. A language whose
on-device model is not installed is refused with where to get it, rather than being sent to Apple
— recognition is *forced* to stay on-device. macOS already had an on-device model for this Mac's
language (English), so no setup was needed here; you can check with `RenameConvert --speech` and
list the installed languages with `RenameConvert --speech languages`.

**Which language it listens in is your choice:** Settings → Tools → Apple Speech →
“Transcription language”. The default is **Auto** — your Mac's language (English (India) on the
machine this was measured on). A recording is listened to in exactly one language, chosen before
it starts: a Hindi recording needs Hindi picked first, or it is heard as English. Only languages
with an on-device model installed on your Mac are offered (8 here, including Hindi and Mandarin
Chinese); the full list, and OCR's, is in [docs/LANGUAGES.md](docs/LANGUAGES.md).

For a single recording, the language can go in the filename instead of Settings:
`lecture+hindi.txt`, `meeting+english.txt`, `voice+hi-in.txt` — a name, a code (`hi-in`,
`en-us`), or a bare language (`hi`, `en`) all work, for that file only. A language with no
installed model is refused by name, listing what is installed, and nothing is changed.

You can also ask for the permission yourself, before the first recording: **Settings → Tools →
Apple Speech → "Allow speech…"**. The button shows what macOS currently says, whether the
on-device model for your language is installed, and offers two ways on:

- **"Allow speech…"** — the app's own words first ("Allow speech to text?"), then macOS's one-time
  prompt. "Not now" backs out with nothing changed.
- **"Open System Settings…"** — once macOS has answered, that is the only place the answer can be
  changed.

Because the app is signed locally rather than with an Apple certificate, macOS may ask for Speech
Recognition again after an update — allow it once more and it works as before.

> **One thing to know:** macOS can only show that prompt when *macOS* started the app. A copy of
> RenameConvert started from a Terminal window is attributed to Terminal, which has no Speech
> Recognition description, so macOS would close the app instead of asking. The app now notices this
> and says so — open it from Applications or Finder instead, and the button works.

Long recordings are read in pieces and the pieces joined, so a three-minute file is not reduced to
its last minute. A recording with no speech in it fails with "No speech was found" instead of
writing an empty file.

### Text to speech

The reverse rename works too: rename a text file to an audio extension — `note.txt` →
`note.mp3` (also `.wav`, `.m4a`, `.aac`, `.flac`, `.ogg`/`.opus`, `.aiff`) — and it is read
aloud. Documents work the same way (`report.docx` → `report.mp3`): the text is taken out first,
then spoken.

The voice follows the language of the text — Hindi text gets a Hindi voice — or a language
modifier in the name (`note+hindi.mp3`, `note+hi-in.mp3`) for that file only. Only voices
already installed on your Mac are used, and nothing is downloaded in the background: a language
with no installed voice is refused by name. `--voices` lists the languages with a voice here;
see [docs/LANGUAGES.md](docs/LANGUAGES.md).

### Modifiers

Add them after a `+` in the filename, before the extension. The converted file gets the clean name.

| Modifier | Effect | Works on |
|----------|--------|----------|
| `+min` | pictures: strip metadata and compress hard (quality 78). Audio: one step down a bitrate ladder (96 → 80 → 64 → 48 → 32), never larger. Video: at most half the file size, never larger | pictures, audio, video — not WAV, FLAC or AIFF, which say so |
| `+80` (1–100) | JPEG/WebP quality | pictures |
| `+1200px` | fit the longest side to 1200 px (never enlarges) | pictures |
| `+2mb`, `+300kb`, `+1.5gb` | keep the file under that size — a picture loses quality then pixels, a recording gets a lower bitrate, a film is re-encoded to fit | pictures, audio, video |
| `+privacy` | pictures: remove GPS, camera and author details, keep exposure (·bmp/ico have none to remove and are only checked). Documents: remove author, company, software and picture details. Sound and video: remove every tag, keeping the streams untouched | every picture target; .pdf, .docx, .odt, .epub, .rtf, .html and any plain-text target; every sound and video target |
| `+50%` | scale both sides by 50% | pictures |
| `+ocr` | read the text in a picture into `.txt` / `.md` | pictures |
| `+transcribe` | turn a recording or a video's sound into `.txt` / `.md` (not needed — `name.txt` alone does it) | audio, video |
| `+mute` | drop the sound track | video |
| `+480p` (144–2160) | scale the video **down** to that height | video |
| `+force` | with a video height, allow scaling up — the picture gains no detail | video |
| `+128kbps` or `+128k` (8–320) | lossy audio bitrate | MP3, M4A, AAC, OGG, OPUS |
| `+keep` | leave the original in place (clean name when the format changes) | everything |

`+480p` and `+128kbps` are examples — any value in the listed range works. `+96k` is the short
form of `+96kbps`.

Video heights only scale down. Asking for a larger size is refused with a message; add `+force`
when you need the bigger frame anyway, for example a TV that only accepts 720p. The picture
does not gain detail — nothing can invent it.

Audio upscaling is refused instead of faked: renaming a 128 kbps file to `+256kbps` explains that
re-encoding cannot add quality, and changes nothing.

**`+privacy`** removes what identifies you or the device. On a picture that is GPS, the camera
make and model, serial numbers, the dates taken, the author and any software notes — while keeping
the photograph's own settings (exposure, aperture, ISO, focal length, lens, orientation). The
**metadata rewrite itself** is lossless: the pixels are copied through untouched, and the test
suite compares them pixel by pixel (zero differing pixels). PNG is the one exception on the
settings side; PNG has nowhere to keep the camera settings that macOS will honour, so a cleaned
PNG keeps the pixels and loses the settings.

**WebP, AVIF and GIF** are cleaned by emptying the wrapper's metadata instead, because macOS cannot
rewrite them at all: a WebP's `EXIF`/`XMP` chunks are renamed and zeroed (and its `VP8X` flags
cleared), an AVIF's `Exif` item and any XMP item are zeroed and unlabelled, and a GIF's XMP block
and comment extensions are emptied. The pixels are byte-identical in every case — the test suite
compares them.

**BMP and ICO have nowhere to put that metadata**: a BMP is a header of sizes and colour
information followed by pixels, and an ICO is a directory of such pictures. There is nothing to
remove, so they are *checked* rather than rewritten — a conversion to one of them is accepted, and
if a writer ever smuggled something into an icon's payload the check refuses it instead of calling
it clean. (A BMP can carry a colour profile; that is not identity information and is kept.)

On a **document** it removes the author, company, title, dates and software fields, and the
details inside any picture the document carries:

| Format | What is removed |
|--------|-----------------|
| PDF | the Info dictionary (author, creator, producer, dates) and the XMP stream; any *other* copy of those keys (an unreferenced object, an inline `/PieceInfo`), page thumbnails, the file `/ID`, an unreferenced XMP packet, and EXIF/IPTC in embedded JPEGs |
| docx | `docProps/` (author, company, software), comment and tracked-change authors, `w:attachedTemplate` and `file:` relationship targets (a path can carry a name), EXIF in `word/media/` pictures |
| odt | `meta.xml`, `settings.xml` (can hold a printer name), thumbnails, tracked-change authors in `content.xml`, EXIF in `Pictures/` |
| epub | `dc:creator`, `dc:contributor`, `dc:date`, iTunes/Calibre leftovers, EXIF in the book's pictures |
| rtf | the `{\info ...}` group (author, company, dates), the revision-author table and the template path |
| html | `<meta>` tags naming the author or the generator, and a "saved from url" comment |

The PDF rewrite keeps the file's byte length: metadata objects become `null` and their references
spaces, so the cross-reference table stays valid and the old values are gone from the file, not
merely unreferenced. A cleaned PDF is then reopened with PDFKit to prove it still loads, and a
cleaned Word, OpenDocument or eBook is checked with the system's own archive test — a file that
would not open is never kept.

On a **sound or video file** it removes the tags the container carries: the title, the artist,
the comment, the copyright, the date, and the location a phone writes. The sound and the picture
are **copied, not re-encoded**, so the file is bit-for-bit what it was — the test suite compares
every frame before and after. When the target cannot hold the streams as they are (a different
kind of file, or a size limit that needs a re-encode), the file is converted with every tag
dropped instead, and the row says so.

A **video that becomes a picture** is cleaned too: `clip+privacy.jpg` gives the first frame with
no camera details.

**Privacy is a promise about the result.** It is refused whenever the result could still carry the
details — a result with no place to remove them — and the row says why instead of labelling an
untouched file "privacy". A document that becomes plain text is accepted, because the text itself
is the whole document and carries no hidden properties; a plain-text file renamed to another
plain-text format with `+privacy` says there is nothing to remove.

Modifiers combine: `holiday+720p+5mb.mp4`. The picture modifiers also work on a **folder** name,
applying to every picture inside it — see [A whole folder at once](#a-whole-folder-at-once).

A modifier is an instruction, so a wrong one is refused instead of quietly ignored. `photo+1080p.jpg`
says that 1080p is a video height and suggests `+1200px`; `+mute` on a picture says a picture has no
sound; `+privacyy` is answered with "Did you mean +privacy?". Nothing is rewritten in those cases.

### Your own shortcuts

If you type the same few modifiers often, name them in **Settings → Formats**. Four are filled in
already:

| Shortcut | Expands to | Use it for |
|----------|-----------|------------|
| `web-ready` | `+1200px` | a photo for a page, chat or slide |
| `share` | `+1200px+privacy` | a phone photo shared without location or camera details |
| `email` | `+2mb` | any picture, video or audio file under an email limit |
| `podcast` | `+128kbps` | voice audio for a message or podcast |

So `photo+share.jpg` means `photo+1200px+privacy.jpg`, and `holiday+share` does the same to a whole
folder. Edit them line by line, delete a line, or add your own; **Restore defaults** brings the four
back. A line the app cannot use is marked with the reason instead of being dropped silently.

Shortcuts are expanded before the normal rules run, so every check still applies. They live in the
app's own settings on this Mac — no account, no sync, no shared list. A shortcut cannot take the
name of a real modifier or a format.

## Safety

Converting should never cost you a file.

- **The original is never deleted.** It is moved to the Trash, renamed
  `<name>-original.<real format>` so it is obvious what it is.
- **A kept original keeps its clean name.** `report.docx` renamed `report+keep.pdf`
  leaves `report.docx` beside the new `report.pdf`; `-original` is only added when
  the two names would collide.
- **Nothing is overwritten.** If the target name already exists, the app stops
  and changes nothing.
- **The output is written to a hidden temporary file first**, checked to be
  non-empty, and only then swapped in. A failed conversion leaves the original
  exactly where it was.
- **Undo** is one click: the converted copy goes to the Trash and the original
  comes back.
- **Ordinary renames are left alone.** Renaming `song.mp3` to `song2.mp3` does
  not re-encode it; same extension and no modifier means nothing to do.

## The app

Click the menu bar icon for the last few conversions, a pause switch, undo, the
error log, and **Convert a File...** for a file whose name already looks right.
**Convert a File...** accepts several files at once, and dropping files onto the popover
converts them the same way (folders dropped there are ignored).
Click any history row to show the result in Finder; a failed row offers **Retry**, a row whose conversion can be undone offers **Undo** (Undo Last in the controls does the most recent one), and **Clear All** empties the list (Undo Last keeps working).
The icon carries a red count while failures sit unread — opening the popover clears it — and
the last 20 conversions are kept across relaunches.

A successful conversion plays the short **Glass** chime; a failure plays the low **Basso** alert, so you can tell what happened without looking at the menu bar.
Both sounds can be switched off in Settings → Folders.

While a conversion runs, its row shows a **Cancel** button: the work stops (the tool is stopped, the recogniser is cancelled) and the original is left exactly as it was — conversions are written to a temporary file first, so nothing half‑done is put in place.

In Finder, right‑click a file → **Services** → **Convert with RenameConvert** opens a small panel offering only the formats this file can become (your pick converts it, in any folder), and **Transcribe with RenameConvert** turns a recording into text beside it in one step. The bundled Finder Sync extension also puts Convert… and Transcribe in Finder's right-click **RenameConvert** submenu and badges items in watched folders (if Finder doesn't list it, enable RenameConvert in System Settings → General → Login Items → Extensions). The Services entries above are separate: if they are not listed, enable them once in System Settings → Keyboard → Keyboard Shortcuts → Services → Files and Folders (tick both RenameConvert entries) — new services start switched off there. The About tab also has a manual **Check for Updates** button — it asks GitHub only when pressed; nothing runs in the background.

**Settings** has four tabs:

- **Folders** — Desktop, Documents, Downloads, Movies, Music, Pictures, or any
  folder you add, **Check My Folders** (finds files whose contents disagree with
  their extension), plus **Open RenameConvert when I log in**.
- **Formats** — what every format can become, what each modifier does, and your
  own named shortcuts.
- **Tools** — engine health, versions, and one-click install, plus the macOS
  pieces (PDFKit, the text engine, Vision, Speech) that need no download. The
  **Apple Speech** row also carries the **"Allow speech…"** button, which asks
  macOS for the Speech Recognition permission.
- **About** — version, and a diagnostics report to copy if something goes wrong.

## Command line

The same binary doubles as a QA tool, which is handy for scripts:

```bash
RenameConvert --tools                 # where each engine was found
RenameConvert --parse "photo+80.jpg"  # how a name is interpreted
RenameConvert --dry-run photo.png     # convert to a temp file, touch nothing
RenameConvert --convert photo.png     # full pipeline, original goes to Trash
RenameConvert --privacy-check pic.ico # can this file be made clean? (runs on a copy)
RenameConvert --audit ~/Desktop       # files whose contents disagree with their extension
RenameConvert --picked photo.png      # the same path the "Convert a File…" button uses
RenameConvert --space ~/Movies        # free space, as the conversion guard sees it
RenameConvert --explain "<error>"     # the guidance a failed conversion would give
RenameConvert --folder ~/Pictures/trip+1200px  # a folder's modifiers, applied to its pictures
RenameConvert --presets               # the named shortcuts in use (--presets defaults for the built-ins)
RenameConvert --speech                # Speech Recognition permission (--speech languages for the list)
RenameConvert --settings tools        # start the app and open the Settings window on a tab
RenameConvert --login status          # is it set to open at login?
RenameConvert --help
```

`--folder` takes the **path** to a folder whose name already carries the modifiers
(`trip+1200px`), not the modifiers on their own.

`--settings` takes a tab name — `folders`, `formats`, `tools` or `about` — and opens the Settings
window on it. It is the shortest route to a tab when you are testing; a name that does not exist is
refused with the list of real ones.

## Project layout

```
Sources/App/       launcher, app state, status item + Settings window
Sources/Core/      watcher, parser, planner, router, records, backup, folders
Sources/Engines/   ImageMagick, FFmpeg, Pandoc, PDFKit, macOS text engine, Vision,
                   Speech, the metadata scrubbers, tool install
Sources/UI/        popover and the four Settings tabs
Tests/             smoke test, the full source × target matrix, fixture generators
Scripts/           the DMG builder
Assets/            app icon and menu bar glyph
CHANGELOG.md       what changed in each version
LICENSE            MIT licence
THIRD-PARTY-NOTICES.md   artwork notices, and the tools the app runs but does not ship
build_app.sh       builds, signs and optionally installs the .app
```

No Xcode project exists on purpose: the whole build is `Package.swift` plus
`build_app.sh`, so it stays readable and reproducible.

## Testing

```bash
swift build -c release
bash Tests/smoke_test.sh          # the behaviour suite
bash Tests/make_fixtures.sh       # one real file per readable format
bash Tests/matrix_test.sh         # every source × every target pair
```

The smoke test covers the filename parser, engine discovery, image, video,
audio, document, PDF and OCR paths, the safety rules, and the refusal
messages — 408 checks, no network, no files left behind (one is skipped until Speech
Recognition is granted to the app).

`Tests/matrix_test.sh` is the wide one: it builds one real file per readable
format with `Tests/make_fixtures.sh`, then asks the app to convert every source
into every target it can write — 1,548 pairs. Each result is checked against the
**bytes** that came out (`file`, not the app's own verdict), so a "success" that
produced the wrong container is a failure. A pair that cannot work has to be
*refused in plain language*, with the original left untouched; a raw engine error
is a failure too. The last group renames a file and checks the bytes that come
out (`--convert`, the same path the watcher uses), not just that an engine would
accept the job. It also verifies that a converted document's PDF no longer contains
LaTeX's substitute font, that a kept original keeps its clean name, that a file whose bytes
cannot be identified is refused rather than reported as "already matching", and that a downloaded
`.json` is ignored instead of logged as a failure.

The matrix also **rebuilds the conversion tables in `docs/CONVERSIONS.md`** from its own
results (`Tests/make_conversion_tables.py`), so every tick in those tables is measured rather
than typed. If the tables and the app ever disagree, the tables are wrong.

## Troubleshooting

**The icon is missing.** The menu bar may simply be full; macOS moves extra
items into the `«` overflow area. Quit a menu bar app or two to free some space.

**"ImageMagick is not installed".** Open **Settings → Tools** and press
**Download**, or run the `brew install` line from the table above.

**A folder is not being watched.** macOS remembers folder permissions per app
location. Keep the app in `/Applications`, then re-tick the folder in
**Settings → Folders** and allow the prompt.

**"RenameConvert is not allowed to use Speech Recognition".** Open **System Settings →
Privacy & Security → Speech Recognition** and switch RenameConvert on, then rename the recording
again. Recognition always happens on this Mac; nothing is uploaded. A language whose model is not
installed is refused — turn on Dictation for it in **Keyboard → Dictation** (the model downloads
once), or see which languages are ready with `RenameConvert --speech languages`.

**The first PDF or OCR takes a while.** A LaTeX-based PDF (Markdown, plain text, or a document
with pictures) needs Tectonic, which downloads its TeX bundle on first use (a few minutes, once).
macOS builds its OCR model on first use (~30 seconds, once). Both are cached system-wide
afterwards; simple Word/ODT/RTF/HTML → PDF does not need Tectonic at all.

**A conversion failed.** The popover shows the engine's message; **Copy Error
Log** puts the full command and output on the clipboard.

## License

[MIT](LICENSE) © 2026 param1903.

RenameConvert is free to use, change and share — in your own projects, at work, or in something you
sell. It comes with no warranty of any kind. The app never deletes your files (originals go to the
Trash), but you are responsible for what you convert.

The app is built on macOS's own frameworks and calls Homebrew tools — ImageMagick, FFmpeg, Pandoc,
Tectonic, librsvg, Ghostscript — as separate programs. None of them is bundled in the `.app` or the
DMG, and each keeps its own licence. The menu bar glyph and app icon are derived from Lucide's
`repeat` icon (ISC, based on Feather's MIT). The exact notices are in
[`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).
