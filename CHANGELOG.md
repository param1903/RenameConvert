# Changelog

All notable changes to RenameConvert. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.12.23] — 2026-12-18

### Added

- **Choose the resolution, with an approximate file size, before converting to a picture.**
  The pages window now offers 72 / 150 / 200 / **300 (default)** / 600 dpi, with each chip
  showing the real pixel size for that page and the preview line giving the approximate
  final size (measured on a text A4 page; photo-heavy pages can be larger). 300 dpi is the
  readable default — 72 dpi, the old PDF default, was fuzzy.
- **Documents become pictures page by page too.** docx, odt, rtf, html, epub, md, txt,
  rst, org, ipynb and legacy doc files now get the same pages + resolution window (the
  document is typeset first, so its real page count is shown). Previously anything over
  one page was refused.
- **The window only appears for picture targets.** PDF → text, document → PDF and
  picture → picture conversions convert as before and never ask.
- **The keep-original tick follows the existing rules.** With `+keep` in the name or the
  Settings “Keep original files” option on, the tick is already set and locked, with the
  reason shown; otherwise it defaults to off (Trash + Undo as before).

## [0.12.22] — 2026-12-18

### Added

- **Choose the pages when a PDF becomes a picture.** Renaming a multi-page PDF to a picture
  format (`report.pdf` → `report.jpg`), or picking a picture format for one in
  **Convert…**, now asks which pages you want: the first page, every page, or specific
  pages typed as `8–15, 20` — for every picture format (JPG, PNG, WebP, HEIC, TIFF, GIF,
  BMP, AVIF, ICO). One page makes the single picture file as before; several pages land in
  a folder named after the file holding `page-08.jpg` and so on, and Undo removes the
  folder and restores the PDF. The same window can keep the original PDF beside the
  pictures; unticked, the usual move-to-Trash behaviour applies. A plain rename of a
  one-page PDF never asks, and converting a PDF to text or documents still carries every
  page with no question asked. Documents (docx and friends) becoming a picture still stop
  at one page, as they did.

## [0.12.21] — 2026-12-13

### Fixed

- **No more blue dots on every file in Finder.** The Finder Sync extension badged every item
  in watched folders (Desktop, Documents, Downloads, Movies, Music, Pictures) with a blue
  circle. It was not a Finder tag and not BetterTouchTool — turning every Finder extension
  off made the dots vanish, and the badge came from this extension. The badge is removed;
  the right-click **RenameConvert → Convert… / Transcribe** submenu and folder watching
  are unchanged.

## [0.12.20] — 2026-12-13

### Fixed

- **The Finder extension has its own name in Activity Monitor.** It previously appeared as a
  second "RenameConvert" row next to the main app. The extension bundle now displays as
  "RenameConvert Finder Extension", so the two processes are easy to tell apart.

### Changed

- **Older releases restored (2026-12-13).** Releases deleted during the earlier
  keep-only-latest cleanup were recreated from their tags with their original DMGs, and
  the December-10 changelog sections were restored. Old releases are no longer deleted.

## [0.12.19] — 2026-12-12

### Added

- **Demo files to try.** The disk image now includes a **Try RenameConvert** folder: a HEIC
  photo, a scanned invoice, a short clip, a song, a Markdown note, and a spoken voice memo,
  generated on the spot (nothing downloaded). Copy them into a watched folder and rename
  them to convert. Regenerate any time with `./Scripts/make_demo_files.sh [folder]`.

## [0.12.18] — 2026-12-12

### Fixed

- **Finder Sync items now sit under a RenameConvert submenu.** Finder flattens a bare menu
  returned by a Finder Sync extension, so in 0.12.17 Convert… and Transcribe appeared as
  separate top-level entries in the context menu. They are now wrapped in a submenu item,
  so right-clicking a file shows **RenameConvert → Convert… / Transcribe** as intended.

## [0.12.17] — 2026-12-10

### Added

- **Finder Sync extension: badges and a RenameConvert submenu in Finder itself.** Items in
  watched folders carry a badge, and right-clicking a file in Finder offers a **RenameConvert**
  submenu with Convert… / Transcribe alongside the Services entries — Convert opens the
  same format panel, Transcribe makes text. The extension hands the selection to the main app
  over a `renameconvert://` URL. If Finder does not list it, enable "RenameConvert" in
  System Settings → General → Login Items → Extensions.

## [0.12.16] — 2026-12-10

### Added

- **Text to speech: rename a text file to an audio extension and hear it read aloud.**
  `.txt` (and documents — Word, PDF, Markdown…) renamed to `.mp3`, `.wav`, `.m4a`, `.aac`,
  `.flac`, `.ogg`/`.opus` or `.aiff` is spoken by a voice already installed on your Mac:
  the language follows the text’s script (Hindi text gets a Hindi voice) or a
  `+hindi`/`+hi-in` modifier in the name. A language with no installed voice is refused by
  name instead of being read in the wrong language. `RenameConvert --voices` lists the
  languages with a voice on this Mac.

### Fixed

- **A small notebook conversion could crash the app.** Reading the tail of a file smaller
  than the tail size underflowed a UInt64 seek offset during post‑conversion validation
  (found by the pairing matrix: picture → notebook). The offset now clamps by construction,
  with a regression check using a picture‑embedded notebook (the shape that reaches the
  tail read).

## [0.12.15] — 2026-12-10

### Added

- **“Convert with RenameConvert” now asks which format.** One Services entry (no list of
  per‑format entries): it opens a small panel offering only the formats this file can
  actually become — confirmed against the conversion planner for these bytes, current
  format excluded — then converts to your pick. With several files selected, only formats
  every file can become are offered. ⌘1–9 choose quickly, Esc cancels.

### Fixed

- **Chooser conversions without modifiers wrote the new format into the old filename**
  (a PDF named `.jpg`). `destinationName` now follows the typed extension whenever it differs
  from the name on disk, not only when modifiers are present. Proven both ways: with the old
  rule a `--to pdf` conversion reported success while producing no `.pdf` file; with the fix
  the `.pdf` lands beside the trashed original.

## [0.12.14] — 2026-12-10

### Fixed

- **Transcribe no longer deletes the recording it just transcribed.** When the staged copy
  was unnecessary (the filename already carried the right media extension — the Finder
  service path), the recogniser worked directly on the source file and its cleanup then
  deleted that source. The router subsequently failed at the Trash step and discarded the
  transcript, while reporting that nothing had changed. Cleanup now only removes a copy
  it actually made. (Watcher renames never hit this: their source is always named `.txt`.)

## [0.12.13] — 2026-12-10

### Fixed

- **Finder “Transcribe with RenameConvert” now actually transcribes.** The 0.12.12 handler
  passed the `transcribe` modifier but left the target extension as the recording’s own
  (`.mp3`), so every invocation was refused instantly (“+transcribe writes a text file”)
  without even asking for Speech permission. The picked conversion now also carries the
  `.txt` target, and identical service requests delivered twice in quick succession are
  treated as one.

## [0.12.12] — 2026-12-10

### Fixed

- **Transcribe from Finder converted twice.** The service renamed the file on disk to
  `name+transcribe.txt` inside what is usually a watched folder, so the watcher converted the
  renamed file *and* the service's own picked conversion ran — the second failed because the
  first had already written the output. The service now passes `transcribe` as a modifier
  through the picked path without renaming anything, so a request converts exactly once.
- **Launching the app while it is already running now exits quietly** instead of running a
  second copy with duplicate watchers.

## [0.12.11] — 2026-12-10

### Fixed

- **Finder Services no longer run twice per click.** With a services provider registered, this
  macOS delivered each request to both the provider method and the delegate fallback — the
  second Transcribe failed because the first had already renamed the file. Delivery is now
  provider‑only, and the Transcribe handler treats an already‑renamed source as done instead
  of an error.

## [0.12.10] — 2026-12-10

### Fixed

- **Finder Services are named and enable‑able.** With the declaration fixed (0.12.9) the services
  appeared in System Settings → Keyboard → Keyboard Shortcuts → Services under the bare titles
  “Convert” / “Transcribe”, **unchecked** — on this macOS new services start disabled there, and
  disabled services are hidden from Finder's menu. The titles now include the app name
  (“Convert with RenameConvert”, “Transcribe with RenameConvert”, like “Convert with Forge”),
  and the README notes the one‑time tick.

## [0.12.9] — 2026-12-10

### Fixed

- **Finder Services still did not appear — the declaration now matches working services
  exactly.** 0.12.8 added `NSPortName` + `NSSendFileTypes`, but the extra
  `NSSendTypes = (public.file-url)` entry apparently vetoed Finder's matching (working
  services on this Mac either omit `NSSendTypes` or use legacy pasteboard names like
  `NSURLPboardType`). It is removed; the handler also accepts path‑string selections.

## [0.12.8] — 2026-12-10

### Fixed

- **Finder Services now appear in Finder's Services menu.** The 0.12.6/0.12.7 declaration
  registered them with the system (`pbs -dump` listed them) but Finder filtered them out:
  working services declare an `NSPortName` and `NSSendFileTypes` (the file types Finder
  matches a selection against), which ours lacked. Both are now declared — Convert for any
  file, Transcribe for audio/video files.

## [0.12.7] — 2026-12-10

### Fixed

- **The Finder Services now actually appear in Finder.** Declaring them in Info.plist registers
  them with the system (visible in `pbs -dump`), but Finder hid the menu entries until the app
  also registered a live services provider (`NSApp.servicesProvider`) — the Convert and
  Transcribe entries now show up under right‑click → Services as intended.

## [0.12.6] — 2026-12-10

### Added

- **Finder Services: right‑click a file → RenameConvert → Convert / Transcribe.** Convert runs
  the same picked conversion as the popover button; Transcribe renames a recording to
  `name+transcribe.txt` and turns it into text. No folder needs to be watched and no picker
  dialog is involved.
- **A manual update check in About.** “Check for Updates” asks GitHub for the latest release
  when pressed — nothing runs in the background — and offers the release page when a newer
  version exists.

## [0.12.5] — 2026-12-10

### Added

- **Undo on any history row.** Every conversion now records how to undo itself (where the
  original went — Trash or kept beside the result), persisted with the history, so its row
  offers **Undo** even after a relaunch and even when it is no longer the most recent
  conversion. “Undo Last” still does the latest one in a click.
- **Cancel the running conversion.** The popover’s working row has a Cancel button: the
  running tool is stopped (or the speech recogniser cancelled), the temporary output is
  discarded, and the original is left exactly as it was. Cancelling a folder batch stops
  the batch and says so in its summary row.

## [0.12.4] — 2026-12-10

### Added

- **Per-file speech language with a `+language` modifier.** `lecture+hindi.txt`,
  `meeting+english.txt`, `voice+hi-in.txt` — by name, full code, or bare language code —
  listens in that language for that file only, overriding the Settings picker. A language
  with no on-device model installed is refused by name, listing the installed languages,
  and nothing is changed. On other kinds of file the row points at the right tool
  (OCR detects its own language).
- **Convert several files at once.** “Convert a File…” now accepts multiple files (converted
  one after another), and files dropped onto the menu‑bar popover convert through the same
  path; dropped folders are ignored.

## [0.12.3] — 2026-12-10

### Added

- **A red failure count on the menu bar icon.** Failures since the popover was last opened show
  as a badge beside the icon (and in its tooltip), so a failed conversion in a watched folder is
  visible even when the sound is missed. Opening the popover clears the count.
- **Conversion history survives relaunches.** The last 20 conversions (kept in
  `~/Library/Application Support/RenameConvert/history.json`) are still there after a restart,
  instead of the list starting empty every launch.
- **A sound on/off switch** in Settings → Folders (“Play a sound when a conversion finishes”),
  for quiet rooms and nights. On by default, as before.

### Changed

- **The popover’s “Copy Error Log” is now a quiet link** (red only while a failure is in the
  list) instead of a prominent red button that was always competing with Undo and
  Convert a File…
- **Long row descriptions wrap instead of truncating**, notably the Apple Speech row in
  Settings → Tools, whose “never sent to Apple” sentence was cut off mid-word.

## [0.12.2] — 2026-12-10

### Fixed

- **You can now choose the transcription language in the app.** Settings → Tools → Apple Speech
  has a “Transcription language” picker listing the languages with an on-device model installed,
  plus Auto (your Mac's language — English (India) on the development machine). Previously a
  recording was always listened to in the system language, so a Hindi recording on an Indian
  English Mac came out as English-shaped garbage. The measured language lists for speech to
  text (8 here) and OCR (33 here, auto-detected) are in `docs/LANGUAGES.md`.

## [0.12.1] — 2026-12-10

### Changed

- **The project is open source under the MIT licence.** `LICENSE` holds the MIT text, and
  `THIRD-PARTY-NOTICES.md` records the artwork's Lucide (ISC) / Feather (MIT) notices and lists the
  Homebrew tools the app runs but never ships — with the reminder that bundling Ghostscript (AGPL)
  or FFmpeg (GPL) would make their licences apply to that bundle. The repository is public.
- **CI no longer runs on every commit.** `build.yml` now runs for a `v*` release tag, a pull
  request, or a manual dispatch — a normal commit to `main` starts nothing. The pairing matrix
  keeps its twice-weekly schedule.
- **The privacy test photo is generated, not redistributed.** `Tests/make_gps_fixture.py` writes a
  JPEG carrying camera make/model, author, dates, exposure settings and GPS; the old Nikon sample
  from an unlicensed dataset is gone, so no third-party photograph ships with the repository.

### Fixed

- **A long recording renamed `.txt` now transcribes instead of timing out at 30 seconds.** The time
  budget was measured from the requested name (`talk.txt`), which AVFoundation cannot open for MP3
  bytes; it is now measured from the staged copy the recogniser actually reads. Partial results that
  revise earlier punctuation are merged instead of appended again (a 15-second clip used to produce
  the transcript restarting itself at every revision), and a budget timeout now keeps what was heard,
  labelled incomplete in the row. Verified on an 18m50s MP3: 22 KB transcript, 4,191 words, start to
  finish, original in the Trash under its real format.
- **The 24 annotated release tags no longer carry a personal email address.** All 64 commits already
  used the GitHub noreply identity; the tag objects `v0.1.5`–`v0.12.0` were recreated with that same
  noreply tagger, pointing at exactly the same commits with the same messages. All 31 releases and
  their assets are intact.

## [0.12.0] — 2026-12-05

### Added

- **A `.mov` renamed `.mp4` is now a real MP4.** Renames inside the MP4 / MOV / M4V family are a
  lossless container change: FFmpeg copies the picture, sound and subtitles and rewrites the brand
  the new name asks for (`-c copy`, `+faststart`). A 335 KB QuickTime screen recording became a real
  `ftypisom` file in under a second with its streams untouched. Streams the target cannot hold —
  ProRes video in an MP4, PCM audio — are refused with a sentence that names `+720p` as the way to
  re-encode; the original is untouched. `+keep` works with the remux too.
- **`+min` now works on video.** It keeps the resolution and aims for at most half the current file
  size through the two-pass size loop. Below a 120 kbps picture floor it refuses instead of
  producing mush; `+5mb` and `+720p` stay the explicit size/height instructions.
- **`+min` on a photo that becomes a PDF** lowers the page quality and strips its metadata
  (measured 66,291 → 50,129 bytes), instead of being accepted and ignored.
- **A failed conversion now sounds different from a successful one.** Success keeps the bright
  **Glass** chime; failure plays the low macOS **Basso** alert, so a problem is audible without
  looking at the menu bar. A folder batch with any failure plays Basso instead of Glass.

### Changed

- **Audio `+min` is relative to the source.** Instead of always writing 96 kbps, it steps one rung
  down the ladder 96 → 80 → 64 → 48 → 32, with a 48 kbps stereo floor and a 32 kbps mono floor.
  The result is verified in bytes (a VBR file or container overhead can defeat the estimate); if it
  did not shrink, one lower rung is tried, and at the floor the app refuses in plain words rather
  than growing the file. An explicit `+128kbps` or `+2mb` still wins.
- **A missed size promise is a failure.** The video size loop (`+5mb`, `+300kb`, now `+min`) used to
  stop after three attempts and report success even when the file was still too big. It now checks
  the bytes and says so, leaving the original untouched.

### Fixed

- **Silent videos no longer lose 64 kbps of their picture budget.** The size maths reserved audio
  bits for every video; a screen recording with no sound track is now measured without them, so
  `+min` and `+5mb` do not refuse it for a phantom sound track.
- **`+min` on a single frame, an animated GIF, a movie/recording turned into text, or a photo turned
  into a Word/HTML/EPUB document is refused by name** instead of being accepted and silently
  ignored.

## [0.11.0] — 2026-12-04

### Added

- **Ask for Speech Recognition permission from the app.** Settings → Tools now has an **Apple
  Speech** row with an **"Allow speech…"** button, so the permission can be granted before the
  first recording instead of at the moment one is needed. The row shows what macOS currently says
  and whether the on-device model for your language is installed — both facts, because a granted
  permission without a model still cannot transcribe.
  The flow is two dialogs on purpose: the app's own words first ("Allow speech to text?" — what
  happens, and that the recording never leaves the Mac), then macOS's one-time prompt. **"Not now"**
  backs out with nothing changed. Once macOS has answered, the button becomes **"Open System
  Settings…"**, which is the only place an answered permission can be changed.
- **`RenameConvert --settings <tab>`** — starts the app and opens the Settings window on a tab
  (`folders`, `formats`, `tools`, `about`). It is the shortest route to a tab when testing. A name
  that does not exist is refused with the list of real ones, rather than silently opening the first
  tab.

### Fixed

- **The app could be killed by macOS while asking for the Speech Recognition permission.** A crash
  report proved the cause: macOS attributes a permission prompt to the process that started the app,
  so a copy of RenameConvert started **from a Terminal window** was attributed to Terminal — whose
  Info.plist carries no `NSSpeechRecognitionUsageDescription`. macOS does not ask in that case; it
  **kills the app** (`termination.namespace = "TCC"`, exit 134). The app now checks who started it
  and refuses *before* asking, with an explanation and the way out ("Open RenameConvert from
  Applications or Finder"). The command line never asked in the first place, and still does not.

### Notes

- The crash was diagnosed with a probe bundle and a four-way launch matrix: the same bundle, run
  from a terminal, crashed; launched by `open -a`, by `open <path>` or from Finder, it prompted and
  worked. The signal is the `__CFBundleIdentifier` macOS leaves in the environment — the app's own
  identifier when macOS started it, the terminal's when a shell did.
- `--speech` now prints a `prompt:` line saying whether this process may ask macOS at all, which is
  what lets the suite check the refusal without ever being granted the permission.
- Suite: **408 checks, 0 failures, 1 skipped** (the real transcript, until Speech Recognition is
  granted to this build).

## [0.10.1] — 2026-12-03

### Fixed

- **A photo renamed `.markdown` was not asked for `+ocr`.** `.markdown` is the same format as
  `.md`, so it now asks for `+ocr` the same way — and `+ocr` can write a `.markdown` file too.
  Before this, `photo.jpg` renamed `photo.md` said "add +ocr" while `photo.jpg` renamed
  `photo.markdown` quietly became a document with the picture in it.
- **A recording renamed `.markdown` was refused as "not a document".** `.markdown` is the same
  format as `.md`, so a recording or a video's soundtrack renamed `.markdown` is now transcribed
  exactly like `.md` and `.txt`.
- **An OCR run that found no words said "Apple Vision failed with exit code 1"** in the row. It now
  says "No readable text was found in <file>." — the plain reason is in the row, not only in the
  error log.

### Notes

- All three were found while cross-checking the documentation against the pairing matrix, and each
  one has a check in the suite now (section 25). The matrix is green: **1,548 pairs — 952 convert,
  596 are refused in plain language, 0 failures.** The 11 picture → `.markdown` pairs now refuse
  instead of silently embedding the picture, and the 18 recording/video → `.markdown` pairs now
  convert instead of being refused.

## [0.10.0] — 2026-12-03

### Added

- **`Tests/matrix_test.sh`** — the full pairing matrix. It builds one real file per readable format
  (`Tests/make_fixtures.sh`) and converts every source into every target the app can write: about
  1,500 pairs. Each result is checked against the **bytes** that came out (`file`, or a JSON parse
  for a notebook), not the app's own verdict, so a "success" with the wrong container is a failure.
  A pair that cannot work has to be refused in plain language with the original untouched.
- **A video can become WebP, HEIC or ICO.** FFmpeg has no muxer for those three, so the frame is
  taken as a PNG and ImageMagick writes the picture.
- **A legacy `.doc` can become a picture** — `textutil` turns it into RTF, the macOS text engine
  prints that as a PDF, and ImageMagick renders the page.
- **`--privacy-check` now understands sound and video.** It cleans a copy the way `+privacy` does
  and then looks again, so a recording answers `clean` instead of always being refused.

### Fixed

- **`+2mb` on a recording was silently ignored.** `song+1mb.mp3` came out at 2.1 MB while the row
  claimed "1mb". The bitrate that fits the limit is now worked out from the length of the
  recording and lowered if the result is still too big; if even the lowest bitrate does not fit,
  the app says so instead of pretending.
- **A renamed legacy `.doc` was read as plain text.** `textutil` reads a file by its *name*, so
  `report.doc` renamed `report.txt` was read as text and the binary came out as mojibake. The
  engine now works on a copy under its real name.
- **`.rst`, `.org` and `.ipynb` were thrown away after a successful conversion.** The app's own
  validator did not know they are plain-text formats, so it reported "the output is a TEXT file,
  not .rst" and kept the original. They now work like every other document target.
- **A notebook with a picture in it was not recognised.** The sniffer read only the first kilobyte,
  and Pandoc writes a notebook's `nbformat` at the *end*. The tail is read too.
- **A document could not become an icon.** ImageMagick's icon writer refuses anything larger than
  256 px, so `notes.md` renamed `notes.ico` failed. The page is scaled to fit now.
- **A GIF, an icon or a PSD could not become a WebM.** VP9 needs a full-range pixel format, which
  the WebM branch was not asking for.
- **A LaTeX file is refused in plain language** instead of "Pandoc failed with exit code 43".
  Pandoc cannot read LaTeX, so a `.tex` file can only be written, never read.
- **A LaTeX file renamed `.md` was quietly renamed as if it were Markdown.** It now gets the same
  plain refusal — the app cannot make a LaTeX file into Markdown.

### Changed

- A picture cannot become a sound file, and a document cannot become a recording or a film. Both
  are now refused in one sentence rather than with a raw engine error.

### Notes

- The **pairing matrix** is now green: **1,548 pairs — 945 convert, 603 are refused in plain
  language, 0 failures.** The 37 failures it found on the first run are all fixed and each one has
  a check in the suite now (section 25).
- The documentation was overhauled against the code: the format lists, the modifier tables, the
  privacy section, the CLI list and the Settings tabs all match what the app does now. The pair
  counts in the README and the conversion reference are the ones the matrix measured, and the
  conversion tables in `docs/CONVERSIONS.md` are **generated from the matrix results** — every tick
  in them is measured rather than guessed.

## [0.9.0] — 2026-12-03

### Added

- **`+privacy` for sound and video.** `clip+privacy.mp4` and `song+privacy.mp3` remove the tags a
  recording carries — the title, the artist, the comment, the copyright, the date and the location
  a phone writes — and keep the picture and the sound **exactly as they were**. FFmpeg copies the
  streams (`-map 0 -c copy`) and drops every tag (`-map_metadata -1`, also for the streams) while
  refusing to sign the file with its own name (`-fflags +bitexact`), so no `©nam`, `©ART`, `©cmt`,
  `©too` or ID3 frame is left. The suite compares every frame before and after: they are
  identical.
- The copy is only possible when the target can hold the source's streams, so the same kind of
  file (or another ISO-BMFF container) is copied and anything else is converted with the tags
  dropped. Either way the result is clean, and the row says which happened: *"tags dropped,
  streams unchanged"* or *"tags dropped, streams re-encoded"*. A size limit (`+5mb`) or a height
  (`+720p`) needs a re-encode, and the row says so — the promise about the metadata still holds.
- **A video that becomes a picture** is cleaned too: `clip+privacy.jpg` gives the first frame
  with no EXIF, as the pictures already did.
- **`--privacy-check <file>`** — a QA hook that says whether a file can be made clean. It works on
  a **copy**, so the file itself is never touched; the answer is `clean` or `refused` with the
  reason. It is the only way to reach the scrubber directly, because every conversion path writes
  a new file first.

### Changed

- `+privacy` on a sound or a video is no longer refused. A result that cannot be cleaned — a text
  file, a spreadsheet — still is, and says why.
- The refusal messages name the formats that can be cleaned, including the new sound and video
  ones.

### Fixed

- The "smuggled payload" safety net for BMP and ICO is now **tested**: an icon whose picture is a
  PNG with EXIF inside is refused by name (the GPS is named) and the file is left untouched. Our
  own icons pass the same check. The reason is plain: an ICO may hold a PNG payload, and a PNG
  *can* carry EXIF.

### Notes

- 37 new checks (section 24); suite 333.
- What cannot be removed is the name of the encoder *inside* the bitstream: the `avcC` box of an
  H.264 track, the LAME header of an MP3 frame, and Matroska's fixed "writing application" field.
  Those name the software, not the person, and cannot change without re-encoding the picture or
  the sound.

## [0.8.1] — 2026-12-03

### Fixed

- **BMP and ICO are no longer refused.** They have nowhere to keep EXIF, XMP or IPTC — a BMP is a
  header of sizes and colour info followed by pixels, an ICO is a directory of such pictures — so
  `photo+privacy.bmp` and `photo+privacy.ico` are now accepted. Nothing is rewritten; the result is
  *checked* with ImageIO, so if a writer ever smuggled metadata into an icon's payload the row
  refuses it rather than calling it clean. (A BMP may carry a colour profile; that is not identity
  information and is kept.) Every picture target this app writes can now take `+privacy`.
- The refusal messages now name the real list (including WebP, AVIF, GIF, BMP and ICO) instead of
  the older four.

### Notes

- 5 new checks; suite 296.

## [0.8.0] — 2026-12-03

### Added

- **`+privacy` for WebP, AVIF and GIF.** macOS cannot rewrite these at all, so their metadata is
  removed through the container instead, with the pixels left byte-identical (the suite compares
  them): a WebP's `EXIF`/`XMP` chunks are renamed to an unknown chunk and zeroed, with its `VP8X`
  flags cleared; an AVIF's `Exif` item bytes are zeroed and its type unlabelled, so readers report
  no EXIF profile at all; a GIF's `XMP DataXMP` block and comment extensions are emptied. `.bmp`
  and `.ico` are now the only picture results that cannot be cleaned.
- **A more thorough PDF clean.** Besides the Info dictionary and the XMP stream: any other copy of
  `Author`/`Creator`/`Producer`/`Title`/`Subject`/`Keywords`/dates wherever a dictionary holds one,
  an inline `/PieceInfo`, page thumbnails (`/Thumb`), the trailer `/ID`, and an uncompressed XMP
  packet that no `/Metadata` reference reaches.
- **Office extras:** a Word file's `w:attachedTemplate` and any `file:` relationship target (a path
  can carry a user name), a tracked change's author in an OpenDocument `content.xml`, an RTF
  `\\*\\template` path, and an HTML "saved from url" comment.

### Changed

- A cleaned PDF is reopened with PDFKit, and a repacked package with `unzip -t`, before it replaces
  the original; a file that would no longer open is refused instead of kept.
- **Settings → About** says **"All installed"** rather than "All four installed" — the number was
  wrong once there were six tools.

### Notes

- 30 new checks (sections 19 and 22); suite 291.
- `MetadataScrubber.supported` now covers the container formats; `heif` is still excluded (ImageIO
  cannot open a `public.heif` destination).

## [0.7.0] — 2026-12-03

### Added

- **Speech to text, on this Mac.** Rename a recording so it ends in `.txt` (or `.md`) and it becomes
  the words that were said; a video gives up its soundtrack the same way. Apple's Speech framework
  does the work and recognition is **forced on-device** — a language whose model is not installed is
  refused with where to get it, never sent to Apple. The first recording asks for permission once
  (System Settings → Privacy & Security → Speech Recognition). Long recordings are read in pieces so
  a three-minute file is not reduced to its last minute; one runs at a time; a silent recording
  fails with "No speech was found" instead of writing an empty file. `+transcribe` is accepted and
  named in the modifier list.
- **`+privacy` for documents.** The author, company, title, dates and software fields are removed
  from **PDF** (the Info dictionary and the XMP stream), **docx** (`docProps/`, comment and
  tracked-change authors), **odt** (`meta.xml`, `settings.xml`, thumbnails), **epub**
  (`dc:creator`/`contributor`/`date`, iTunes/Calibre leftovers), **rtf** (the `{\info}` group and
  the revision-author table) and **html** (`<meta>` author/generator tags) — and the GPS tucked away
  inside any picture the document carries. Pictures embedded in a PDF have their EXIF/XMP and IPTC
  markers turned into comments; pictures in a docx/odt/epub go through the picture scrubber.
  `report+privacy.pdf` cleans the file in place (no conversion at all).
- `--speech [request|languages]` — show the permission, ask for it once, or list the languages whose
  model is on this Mac.

### Changed

- A photo renamed `photo+privacy.pdf` or `photo+privacy.docx` used to be refused; the embedded
  picture can now be cleaned, so it succeeds — and is verified. The same for a PDF or Word page
  becoming a picture.
- A plain-text file has nowhere to hide a property, so `+privacy` on one says exactly that instead
  of doing nothing quietly. A result that can hold neither the picture nor the document properties
  (a `.gif`, a spreadsheet) is still refused, by name.

### Notes

- New files: `Sources/Engines/DocumentScrubber.swift`, `Sources/Engines/SpeechEngine.swift`.
  `build_app.sh` writes `NSSpeechRecognitionUsageDescription` into the app's Info.plist.
- The PDF rewrite keeps the file's byte length (metadata objects become `null`, references become
  spaces), so the cross-reference table stays valid and the old bytes are gone, not merely
  unreferenced. Repacked ZIP documents are checked with `unzip -t` before they replace the original.
- 39 new checks (sections 22 and 23); suite 261 — one of them is skipped until Speech Recognition
  has been granted to the app.
- The speech recogniser opens a file by its extension, so a recording renamed `.txt` was answered
  `Cannot Open`; it is now given a temporary copy named with its real format. Found by testing the
  real path, not the fake one.
- The suite's Trash cleanup now goes by creation time. Moving a file to the Trash keeps its original
  modification time, so the old `-newer` test matched nothing and the residue quietly accumulated.

## [0.6.2] — 2026-12-03

### Fixed

- **`+privacy` could claim success while the location and camera details survived.** A photo
  renamed to `photo+privacy.pdf` (or `.docx`, `.gif`, `.webp`) embeds the original bytes, so the
  GPS tag was still inside — but the row said "privacy" and the original went to the Trash. Those
  results are now refused before anything is written, with the reason and the formats that can be
  cleaned (`.jpg`, `.png`, `.tiff`, `.heic`).
- **The reverse direction too:** a PDF or Word file renamed to `report+privacy.jpg` brought its own
  metadata across, so it is refused as "pictures only". `+privacy` on a document is refused rather
  than pretending documents are scrubbed.
- **`.heif` targets are refused before encoding.** `heif` is compared as `heic`, but ImageIO cannot
  re-open a `public.heif` destination for lossless metadata rewriting, so the picture used to be
  encoded and then rejected with a vague message. The check now uses the extension actually
  written, and `heif` is no longer advertised as cleanable.

### Notes

- `MetadataScrubber.supported` is the single list the router checks; `heif` was removed from it.
- 9 new checks (section 19), covering the refused PDF/Word/`heif` results and the untouched
  originals; suite 222.

## [0.6.1] — 2026-12-03

### Added

- **Four default shortcuts**, ready on first launch: `web-ready` (`+1200px`), `share`
  (`+1200px+privacy`), `email` (`+2mb`) and `podcast` (`+128kbps`). They are ordinary lines in
  Settings → Formats, so they can be edited, deleted or added to.
- **Restore defaults** in the shortcut editor.
- **Line-by-line feedback**: a shortcut line that is malformed, misspells a modifier, or reuses a
  real modifier/format name is shown in orange with the reason instead of being ignored.
  Deleting every line really means "no shortcuts" — the defaults do not creep back until you ask.
- `--presets [defaults]` — show the active shortcuts (or the built-in list) and any skipped line.

### Notes

- The built-in list is only offered while the setting has never been saved; an explicitly emptied
  box stays empty. Tests use `RENAMECONVERT_PRESETS` so they never read or write the user's list.
- Inside the app the store uses `UserDefaults.standard`; naming the app's own bundle id as a
  *suite* made macOS log a warning. The bare CLI binary has no bundle id, so it uses the suite
  name to reach the same file.
- 12 new checks (section 21); suite 213.

## [0.6.0] — 2026-12-03

### Added

- **Your own shortcuts.** Name a few modifier sets once in Settings → Formats
  (`web-ready = +1200px+privacy`) and type `photo+web-ready.jpg` instead. Works on folder names
  too, is expanded before every rule runs, and is stored locally in the app's settings — no
  account, no sync, no shared gallery. A shortcut cannot take a real modifier or format name.
- **Ghostscript is a first-class tool.** It now appears in Settings → Tools with its path, version
  and a Download button, instead of only being named in an error when a PDF needed it.
- `--parse` shows a shortcut's expansion, so the mapping is visible from the terminal.

### Fixed

- **A modifier the file cannot honour is refused instead of silently ignored.** `photo+1080p.jpg`
  used to re-encode the picture at the same size and report success; it now says 1080p is a video
  height and suggests `+1200px`. Same for `+1200px` on a video (`+720p`), `+mute` on a picture,
  `+privacy` on a video, a picture quality on audio, and `+ocr` on a picture that is not becoming
  text. A typo such as `+privacyy` is answered with "Did you mean +privacy?". Nothing is written
  in any of these cases.
- **CI action versions** moved off Node 20 (`checkout@v7`, `upload-artifact@v7`), clearing the
  deprecation warning.

### Notes

- New `ModifierRules` classifies each modifier, knows which family of file can honour it, and
  suggests a close spelling with a small Levenshtein distance. `PresetStore` parses the shortcut
  text, expands up to four nested levels, and stops on a cycle.
- 18 new checks (section 21), including a refused typo, a refused video height, a refused picture
  size on video, and a shortcut that resizes **and** cleans metadata. Suite 201.

## [0.5.0] — 2026-12-03

### Added

- **Folder conversion.** Rename a folder with picture modifiers and the app applies them to every
  picture directly inside it: `holiday+1200px` resizes each photo, `delivery+privacy` cleans each
  one, `archive+min` shrinks and strips them. The folder is renamed back to its clean name when
  that name is free, so the modifier is consumed exactly like it is on a file.
  Non-pictures and files that already carry modifiers are skipped and counted; subfolders are
  never entered; at most 100 files are processed per folder, and the row says how many were left.
  A format name in a folder (e.g. `holiday+jpg`) is refused — a folder holds mixed kinds.
- **`--folder <path>`** — the same batch from the terminal, which is how it is tested without the
  menu bar. Prints one row per picture, a summary, and any rename.
- A note in Settings → Formats that folder names accept the picture modifiers.

### Notes

- The watcher now tracks folders as well as files (`FolderWatcher.onNewFolder`); a folder rename
  is queued on the same serial queue as a file conversion, so batches can never overlap.
- A watched folder is never renamed back: that would break its own watcher's path. The pictures
  are still converted. This is the one place where the modifier is not consumed.
- 14 new smoke checks (section 20); suite 183.
- CI installs **poppler**, so the font check runs there too; a missing `pdffonts` is now reported
  as *skipped* with the install command instead of silently dropping out of the count (the runner
  said 182 checks, 0 skipped, which is how it was noticed).

## [0.4.1] — 2026-12-03

### Added

- **A disk image for installation** (`Scripts/make_dmg.sh`): the app, an Applications shortcut
  and an "Open Me First" note. The script mounts what it built, runs the app from inside,
  checks the signature and detaches — so a broken image fails the build instead of shipping.
  CI builds and verifies it on every push. The zip is still published beside it.

## [0.4.0] — 2026-12-03

### Added

- **`+privacy`** — removes what identifies you or the device (GPS, camera make and model, serial
  numbers, the dates taken, the author, software notes, and all XMP/IPTC) while keeping the
  photograph's own settings (exposure, aperture, ISO, focal length, lens, orientation).
  Lossless on JPEG, TIFF and HEIC: the compressed pixels are copied through untouched (verified:
  zero differing pixels) and only the metadata is rewritten. PNG is cleaned by removing its
  metadata chunks — its pixels stay identical, but PNG cannot keep the camera settings that macOS
  will honour. AVIF, WebP, GIF and video are refused with a plain sentence instead of being left
  dirty. Income: 15 new smoke checks (section 19) and a real GPS photo as a fixture.
- `--explain "<engine error>"` — the guidance a failed conversion row would show, for QA.

### Fixed

- **A missing Ghostscript is now named.** ImageMagick reads PDF pages through `gs`; without it the
  row said "exit code 1" and the cause stayed in a log. It now says
  `brew install ghostscript` and leaves the file alone.
- **CI installs Ghostscript**, which is why the runner's text→picture and scanned-PDF checks were
  failing while passing locally.
- **The scanned-PDF check accepted an error message as success** — it only looked for the word
  OCR. It now requires the conversion to have actually succeeded.

### Notes

- `CGImageDestinationCopyImageSource` treats the metadata you pass as a **filter** over the
  source's own: named tags survive, the rest is dropped, and the pixels are copied. Removing tags
  from a mutable copy of the source metadata does not work — the original block comes back.
  PNG's `eXIf` chunk ignores all of this and is copied verbatim, hence the chunk surgery.

## [0.3.6] — 2026-12-03

### Added

- **A size in the name is a promise.** `photo+300kb.jpg` or `photo+2mb.jpg` writes the picture,
  measures it, and tries again — spending quality first and pixels only after that — until it
  fits. If it cannot, it says so and changes nothing.
- **A free-space check before every conversion.** A nearly full disk is refused up front with a
  plain message instead of risking a half-written file. `--space <path>` shows what the guard
  sees.
- **Continuous integration** (`.github/workflows/build.yml`): build, the full smoke suite, the
  app bundle and `codesign --verify`, on every push to `main` and every pull request.

### Fixed

- **The size loop measured the previous file.** `BackupManager.fileSize` used `URL.resourceValues`,
  which caches: every retry reported the first attempt's size. It now uses a real `stat`.
- **Two smoke checks never ran.** They called a `check()` helper that did not exist, so the shell
  reported nothing and the suite counted one fewer assertion. The helper is defined now and both
  run (one of them is the ad-hoc signature check).

## [0.3.5] — 2026-12-02

### Added

- **`+force`** — with a video height, it allows scaling up. For the real case where a device,
  player or platform insists on a larger frame, e.g. `clip+720p+force.mp4`.

### Changed

- **Video heights now scale down only.** Asking for a bigger size on a smaller video is refused
  with an actionable message instead of silently producing a larger file with no extra detail:
  *"This video is 360p. Scaling up to 720p cannot add detail. If you need a 720p file for a
  device, add +force to the name."* Downscaling is unchanged.

## [0.3.4] — 2026-12-02

### Changed

- **The modifier table now uses one shape for values with a range:** `+480p` (144–2160) and
  `+128kbps` (8–320), matching the existing `+80` (1–100). A single line under the table says
  those are examples, so the Effect column no longer carries prose. Same wording in the README,
  `docs/CONVERSIONS.md` and the in-app Formats tab.

## [0.3.3] — 2026-12-02

### Fixed

- **Excel workbooks and PowerPoint decks now get a plain answer** instead of a Pandoc error or
  silence: *"This is an Excel workbook. RenameConvert cannot convert spreadsheets — open it in
  Numbers or Excel and export a PDF."* Nothing is changed.
- **A ZIP container is no longer assumed to match any document target.** `book.epub` renamed
  `.docx` used to report "no conversion needed" and stay an EPUB; it now really becomes Word.
  A workbook renamed `.docx` is refused instead of being left mislabelled.
- A plain `.zip` renamed to a document target now says it is an archive, not a document.

### Changed

- Video height modifiers are documented for the whole range, **144p–2160p** (`+360p` and
  `+480p` always worked, they were simply missing from the docs). The smoke suite now proves
  both.

## [0.3.2] — 2026-12-02

### Added

- **The smoke suite grew from 93 to 135 checks** and now covers:
  - **edge cases** — spaces, emoji, non-Latin filenames, 0-byte files, truncated
    files, read-only folders, missing paths, and a 50-file batch;
  - **a format matrix** — every writable picture, audio, video and document target is
    converted and checked for the right container or codec;
  - **packaging and timing** — bundle version vs `build_app.sh`, bundle id, `NSPrincipalClass`,
    `codesign --verify`, the bundled binary runs, and an image conversion under 3 s;
  - **WMV** — FFmpeg's `asf` muxer builds a real sample, so WMV → MP4 is now exercised too.

### Fixed

- **Markdown or plain text renamed `.html`, `.rtf` or `.tex` did nothing.** The app treated
  every text file as already matching, so `notes.md` → `notes.html` stayed Markdown. It now
  looks at the bytes first: a real HTML, RTF or TeX file is still left alone, anything else is
  converted.
- **`.ogg` output was rejected as the wrong format.** The file is Ogg Opus, which is correct
  for `.ogg`; the validator now accepts the Ogg/Opus pair in both directions.

### Changed

- The suite removes only the Trash entries it created; a run now leaves **zero** behind.
- Section headers are numbered consistently (1/18 … 18/18) instead of the old 1/9 … 15/15.

## [0.3.1] — 2026-12-02

### Added

- **Clear All** beside "Last conversions", so the history list can be emptied without quitting
  the app. "Undo Last" keeps working — it is a separate safety net, not part of the list.
- Updated popover screenshot for the README (0.3 era: Convert a File..., Clear All, new rows).

## [0.3.0] — 2026-12-02

Batch 2 formats, plus the documentation to go with them.

### Added

- **WMV, FLV and TS** can become MP4 and the other video formats. They are sources only — this
  app never writes those containers.
- **OPUS** both ways: `voice.opus` → `.mp3`, and `.mp3` → `.opus` (written as Ogg Opus).
- **Legacy Word `.doc`** → docx, odt, rtf, html, txt, md and PDF, through macOS `textutil`.
- **RST, Org and Jupyter notebook** as document *targets*; `ipynb` also works as a source, so a
  notebook becomes Markdown.
- **Settings → Formats** tab: what can become what, every modifier, and the deliberate limits,
  explained inside the app instead of only in the README.

### Fixed

- The "wrong output format" message printed a literal `\(actual)` instead of the real format.
- Opus files were reported as OGG, so their Trash copy was named `-original.ogg`.

## [0.2.2] — 2026-12-02

### Added

- **Audio quality modifiers.** `song+96kbps.mp3` picks the bitrate (8–320), and `song+min.mp3`
  compresses to 96 kbps. Before this, a `+128kbps` in the name was silently ignored and every
  MP3 was written at 192 kbps.
- **Upscaling is refused, not faked.** Renaming a 128 kbps file to `+256kbps` now says
  *"This file is already 128 kbps. Re-encoding at 256 kbps cannot add quality, so nothing was
  changed."* — the original is untouched.
- **Lossless targets explain themselves.** `+128kbps` or `+min` on WAV, FLAC or AIFF says a
  bitrate does not apply and points at MP3/M4A/AAC/OGG instead.

### Changed

- A refusal from an engine is now the headline message in the history row instead of a generic
  "FFmpeg failed with exit code 1".

## [0.2.1] — 2026-12-02

### Added

- **librsvg is now listed in Settings → Tools**, with its path, version and a Download button,
  so the SVG renderer is checked like the other tools instead of being invisible.
- `--picked <file>` QA helper: runs the same code path as the Convert a File... button.

### Fixed

- **A file converted by hand could look like nothing happened.** Converting in place keeps the
  filename, so the history row was easy to miss and Finder often shows a stale size. The popover
  now opens automatically when a hand-picked file finishes, and the row reads
  "name.pdf (converted)" instead of repeating the same name.

## [0.2.0] — 2026-12-02

The scheduled day: six improvements and five new formats.

### Added

- **Convert a File...** in the popover — for a file that is already sitting there with the
  wrong contents (a TIFF named `.pdf`). It runs the same conversion path as a rename.
- **Click a history row** to show the result in Finder, and **Retry** on a failed row.
- **Check My Folders** in Settings → Folders (also `--audit <folder>`): lists files whose
  contents disagree with their extension and converts them on demand.
- **Scanned PDF → text.** A PDF with no text layer has its pages rendered and read with Apple
  Vision, so `scan.txt` made from a paper scan finally works.
- **Resize modifiers:** `+1200px` fits the longest side and never enlarges, `+50%` halves both.
- **SVG → pictures and PDF**, drawn by librsvg (ImageMagick's own SVG reader drops text).
- **PSD → pictures and PDF**, with layers flattened.
- **ICO ↔ PNG**, capped at a 256 px icon.
- **MP4 ↔ GIF** — animated GIF output with a palette pass, and GIF straight to H.264 MP4.
- **AIFF** joins the audio formats (`aif` is accepted as the same thing).

### Fixed

- ImageMagick is now told the *real* format of a renamed file (ICO, SVG, PSD). It trusts the
  filename extension first, so `favicon.ico` renamed `.png` used to be refused outright.

## [0.1.6] — 2026-12-01

### Fixed

- **Downloads no longer show up as failed conversions.** A file that arrived in a watched
  folder with an extension the app cannot produce — a `.json`, `.dmg`, `.pkg` — was logged as
  a red failure ("cannot produce .json files yet"). That is a missing feature, not a mistake,
  and the file was never touched. Such files are now skipped silently; only a name that asks
  for a format the app *can* make is acted on. Real mistakes (like `+pdf` used as a modifier)
  still get their explanation.

## [0.1.5] — 2026-12-01

A testing pass over the whole app. One real bug was found in the safety path and fixed.

### Fixed

- **A file the app could not identify was silently skipped.** Renaming random or
  corrupt bytes to `photo.jpg`, or an empty file to `report.pdf`, reported
  *"already matches its extension"* and changed nothing. Such a file now goes
  through the real conversion path, so it either converts or fails with the
  engine's message — and the original is always left untouched.
- **Text files shorter than 12 bytes were not recognised as text.** A 5-byte
  `todo.txt` looked "unknown" to the file sniffer. Short files now go through the
  text check, so ordinary renames of small text files stay silent as intended.
- **A 0-byte file reported a false success.** It now says
  *"This file is empty (0 bytes). Nothing was changed."*

### Tests

- The "video → picture" smoke check never actually ran: it reused a clip that an
  earlier section had already deleted. It now builds its own clip and verifies
  that a real JPEG came out.
- Added checks for unidentifiable bytes (refused, original untouched) and for
  empty files. The suite is now 61 checks, all offline.

## [0.1.4] — 2026-12-01

### Added

- **Settings → Tools** lists the whole conversion stack, with the engines built
  into macOS (PDFKit, the macOS text engine, Apple Vision) kept separate from the
  four downloadable tools — no path, no version, no Download button for built-ins.
- Tectonic's row now describes its real remaining job (PDF from Markdown, plain
  text, and picture-heavy documents) instead of being called "the PDF tool".

## [0.1.3] — 2026-12-01

### Fixed

- **Simple Word/ODT/RTF/HTML → PDF keeps the document's own fonts and sizes.**
  They are printed by the macOS text engine instead of being retyped by LaTeX.
- **A kept original keeps its clean name** when the format changes
  (`report.docx` beside `report.pdf`), instead of gaining an `-original` tag.

## [0.1.2] — 2026-12-01

### Added

- **Open at login** toggle in Settings, owned by macOS (`SMAppService`), plus
  `--login status|on|off` for checking it from the terminal.

## [0.1.1] — 2026-12-01

### Fixed

- **Renames were ignored when the new extension matched the name.** A file whose
  bytes disagreed with its extension is now always converted.
- **Multi-page TIFF → PDF keeps every page.** ImageMagick's PDF writer only emitted
  the first frame; pages are now rendered individually and merged.

## [0.1.0] — 2026-12-01

### Added

- First release: a menu bar app that converts a file when you change its
  extension or add a `+modifier`.
- Images (JPG, PNG, WebP, HEIC, TIFF, GIF, BMP, AVIF), video and audio via
  FFmpeg, documents via Pandoc and Tectonic, PDF handling via PDFKit, and OCR via
  Apple Vision.
- Cross-kind conversions: photos into PDFs and documents, documents and text into
  pictures, video into a frame, PDF into text.
- Multi-folder watching, keep-originals, hover tooltip, and Settings with
  Folders / Tools / About tabs.
- Safety first: never overwrite, convert to a hidden temporary file, verify the
  bytes, then move the original to the Trash as `<name>-original.<real format>`.

<!-- Version links -->
[0.1.0]: https://github.com/param1903/RenameConvert/tree/v0.1.0
[0.1.1]: https://github.com/param1903/RenameConvert/compare/v0.1.0...v0.1.1
[0.1.2]: https://github.com/param1903/RenameConvert/compare/v0.1.1...v0.1.2
[0.1.3]: https://github.com/param1903/RenameConvert/compare/v0.1.2...v0.1.3
[0.1.4]: https://github.com/param1903/RenameConvert/compare/v0.1.3...v0.1.4
[0.1.5]: https://github.com/param1903/RenameConvert/compare/v0.1.4...v0.1.5
[0.1.6]: https://github.com/param1903/RenameConvert/compare/v0.1.5...v0.1.6
[0.2.0]: https://github.com/param1903/RenameConvert/compare/v0.1.6...v0.2.0
[0.2.1]: https://github.com/param1903/RenameConvert/compare/v0.2.0...v0.2.1
[0.2.2]: https://github.com/param1903/RenameConvert/compare/v0.2.1...v0.2.2
[0.3.0]: https://github.com/param1903/RenameConvert/compare/v0.2.2...v0.3.0
[0.3.1]: https://github.com/param1903/RenameConvert/compare/v0.3.0...v0.3.1
[0.3.2]: https://github.com/param1903/RenameConvert/compare/v0.3.1...v0.3.2
[0.3.3]: https://github.com/param1903/RenameConvert/compare/v0.3.2...v0.3.3
[0.3.4]: https://github.com/param1903/RenameConvert/compare/v0.3.3...v0.3.4
[0.3.5]: https://github.com/param1903/RenameConvert/compare/v0.3.4...v0.3.5
[0.3.6]: https://github.com/param1903/RenameConvert/compare/v0.3.5...v0.3.6
[0.4.0]: https://github.com/param1903/RenameConvert/compare/v0.3.6...v0.4.0
[0.4.1]: https://github.com/param1903/RenameConvert/compare/v0.4.0...v0.4.1
[0.5.0]: https://github.com/param1903/RenameConvert/compare/v0.4.1...v0.5.0
[0.6.0]: https://github.com/param1903/RenameConvert/compare/v0.5.0...v0.6.0
[0.6.1]: https://github.com/param1903/RenameConvert/compare/v0.6.0...v0.6.1
[0.6.2]: https://github.com/param1903/RenameConvert/compare/v0.6.1...v0.6.2
[0.7.0]: https://github.com/param1903/RenameConvert/compare/v0.6.2...v0.7.0
[0.8.0]: https://github.com/param1903/RenameConvert/compare/v0.7.0...v0.8.0
[0.8.1]: https://github.com/param1903/RenameConvert/compare/v0.8.0...v0.8.1
[0.9.0]: https://github.com/param1903/RenameConvert/compare/v0.8.1...v0.9.0
[0.10.0]: https://github.com/param1903/RenameConvert/compare/v0.9.0...v0.10.0
[0.10.1]: https://github.com/param1903/RenameConvert/compare/v0.10.0...v0.10.1
[0.11.0]: https://github.com/param1903/RenameConvert/compare/v0.10.1...v0.11.0
[0.12.0]: https://github.com/param1903/RenameConvert/compare/v0.11.0...v0.12.0
[0.12.1]: https://github.com/param1903/RenameConvert/compare/v0.12.0...v0.12.1
[0.12.2]: https://github.com/param1903/RenameConvert/compare/v0.12.1...v0.12.2
[0.12.3]: https://github.com/param1903/RenameConvert/compare/v0.12.2...v0.12.3
[0.12.4]: https://github.com/param1903/RenameConvert/compare/v0.12.3...v0.12.4
[0.12.5]: https://github.com/param1903/RenameConvert/compare/v0.12.4...v0.12.5
[0.12.6]: https://github.com/param1903/RenameConvert/compare/v0.12.5...v0.12.6
[0.12.7]: https://github.com/param1903/RenameConvert/compare/v0.12.6...v0.12.7
[0.12.8]: https://github.com/param1903/RenameConvert/compare/v0.12.7...v0.12.8
[0.12.9]: https://github.com/param1903/RenameConvert/compare/v0.12.8...v0.12.9
[0.12.10]: https://github.com/param1903/RenameConvert/compare/v0.12.9...v0.12.10
[0.12.11]: https://github.com/param1903/RenameConvert/compare/v0.12.10...v0.12.11
[0.12.12]: https://github.com/param1903/RenameConvert/compare/v0.12.11...v0.12.12
[0.12.13]: https://github.com/param1903/RenameConvert/compare/v0.12.12...v0.12.13
[0.12.14]: https://github.com/param1903/RenameConvert/compare/v0.12.13...v0.12.14
[0.12.15]: https://github.com/param1903/RenameConvert/compare/v0.12.14...v0.12.15
[0.12.16]: https://github.com/param1903/RenameConvert/compare/v0.12.15...v0.12.16
[0.12.17]: https://github.com/param1903/RenameConvert/compare/v0.12.16...v0.12.17
[0.12.18]: https://github.com/param1903/RenameConvert/compare/v0.12.17...v0.12.18
[0.12.19]: https://github.com/param1903/RenameConvert/compare/v0.12.18...v0.12.19
[0.12.20]: https://github.com/param1903/RenameConvert/compare/v0.12.19...v0.12.20
[Unreleased]: https://github.com/param1903/RenameConvert/compare/v0.12.20...HEAD
