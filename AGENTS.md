# RenameConvert — project rules for future sessions

Native macOS menu bar utility (Swift + SwiftUI). The user does **not** write code and acts as
QA tester. Keep explanations plain, give copy-paste commands, and never require Xcode.

## Non-negotiable environment constraints

- **No Xcode, no `.xcodeproj`, no `xcodebuild`.** Only Xcode Command Line Tools
  (`swift`, `swift build`). SwiftPM only.
- Target **macOS 14+**, Apple Silicon (`arm64`). `Package.swift` is the only build definition.
- `build_app.sh` must keep working: `swift build -c release`, then assemble
  `build/RenameConvert.app` with `Contents/MacOS/RenameConvert` and `Contents/Info.plist`
  containing `LSUIElement = true` (menu bar only, no Dock icon), then ad-hoc codesign.
- Launch by double-click or copy to `/Applications` (`./build_app.sh --install`).
- **CLT gotcha (hit 2026-12-01):** Xcode Command Line Tools do not ship the `SwiftUIMacros`
  plugin, so the `@State` macro fails with "external macro implementation type
  'SwiftUIMacros.StateMacro' could not be found". Do **not** use `@State` in this project.
  Use `@StateObject` + a small `ObservableObject` (see `SettingsFeedback` in SettingsView.swift),
  or keep state in `AppState`. `@StateObject`, `@EnvironmentObject`, `@Published` are fine.
  `swift build` also prints harmless `ld: warning: search path '…/CommandLineTools/Developer/…'`
  linker warnings — they come from the toolchain, not from this code.

## Architecture (one file each, < 200 lines)

```
AGENTS.md
Package.swift
build_app.sh
Sources/App/      RenameConvertApp.swift (@main launcher + CLI), FolderCommand.swift, AppState.swift,
                  StatusItemController.swift (NSStatusItem + tooltip + AppDelegate + SettingsWindow),
                  SettingsCommand.swift (`--settings <tab>`),
                  RenderPDFCommand.swift (hidden `--render-pdf` helper used by the rich-text engine)
Sources/Core/     FolderWatcher.swift (+ OutputGuard), FolderPlan.swift, FolderJob.swift,
                  ModifierRules.swift, PresetStore.swift,
                  FilenameParser.swift (+ FileSignature),
                  LaunchAtLogin.swift (SMAppService login item + its Settings view model),
                  ConversionPlanner.swift (which engine for which pair), ConversionRouter.swift
                  (runs it, then trashes the original), ConversionRecord.swift (+ AppInfo,
                  ConversionOutcome, diagnostic report), BackupManager.swift, FolderCatalog.swift,
                  SettingsTab.swift (the four Settings tabs), SpeechPermissionSummary.swift
                  (the wording of the Speech permission, pure functions)
Sources/Engines/  BinaryResolver.swift, CommandRunner.swift, ToolInstaller.swift, ImageEngine.swift,
                  MediaEngine.swift (+Audio, +Privacy, +Remux), SpeechEngine.swift (Apple Speech, on-device transcription)
                  + SpeechEngine+PromptSafety.swift (may this process ask macOS at all?),
                  DocumentEngine.swift (pandoc), MetadataScrubber.swift (picture privacy),
                  DocumentScrubber.swift (privacy for pdf/docx/odt/epub/rtf/html),
                  PDFEngine.swift (PDFKit: read a
                  PDF, or typeset a one-page PDF and render it), RichTextPDFEngine.swift (macOS
                  text engine: prints a simple docx/odt/rtf/html with its own fonts), VisionEngine.swift
Sources/UI/       MenuBarPopoverView.swift, SettingsView.swift (tabs), ToolsView.swift, AboutView.swift,
                  SpeechPermissionView.swift (the "Allow speech…" row and its dialogs)
Sources/FinderSyncExtension/
                  FinderSyncExtension.swift (FIFinderSync: watched-folder badges + right-click
                  Convert/Transcribe submenu; compiled by build_app.sh into the .appex,
                  not part of the SwiftPM target)
Assets/           AppIcon.icns, MenuBarIcon.png + MenuBarIcon@2x.png (template, bundled),
                  MenuBarIcon.svg, AppGlyph.png, make_icon.swift (regenerates the icon)
Tests/            smoke_test.sh, make_dummy_files.sh
```

Rules of thumb:
- New behaviour goes into the matching existing file. If a file would pass 200 lines, move the
  data/formatting helper next to its type instead of inventing new files. Do not restructure the
  tree without asking the user.
- No third-party Swift dependencies. External work happens via CLI tools.
- Engine split: `ImageEngine` (ImageMagick), `MediaEngine` (FFmpeg), `DocumentEngine` (Pandoc),
  `VisionEngine` (Apple Vision OCR, in-process, no binary).
- **No SwiftUI `MenuBarExtra`.** It cannot show a hover tooltip, so the menu bar item is a plain
  `NSStatusItem` in `StatusItemController` (template PNG `MenuBarIcon`, hover text
  "RenameConvert — watching <folders>"). The app shell is an `NSApplication` + `AppDelegate`
  (`RenameConvertApp.swift`), and the Settings window is owned by `SettingsWindow.shared` — never
  use SwiftUI `Settings`/`openSettings()` again.
- `Info.plist` keeps `LSUIElement = true` **and** `NSPrincipalClass = NSApplication`
  (the latter matches other menu bar apps; without it AppKit never exposes the status item).
- **Finder Services** live in that same plist (`NSServices`: “Convert with RenameConvert” +
  “Transcribe with RenameConvert” — the app name belongs in the title, or users cannot tell
  ours from anyone else's bare “Convert” in the flat Services list and the Keyboard Shortcuts
  pane; new services also start **unchecked** there on this macOS (Settings → Keyboard →
  Keyboard Shortcuts → Services → Files and Folders), and Finder hides unchecked services
  completely — the README documents the one‑time tick),
  `public.file-url` in, nothing back) and are handled by `FinderServiceProvider` in
  `StatusItemController.swift` (the `AppDelegate.application(_:userData:error:)` method is only
  the fallback) — Convert feeds the picked path; Transcribe first renames a
  recording to `name+transcribe.txt`. **The app must also set `NSApp.servicesProvider`** in
  `applicationDidFinishLaunching`, **and each service must declare `NSPortName` plus
  `NSSendFileTypes`** (Convert: `public.item`; Transcribe: `public.audio`/`public.movie`/
  `public.video`): plist+provider registration alone puts the services in `pbs -dump` but
  Finder hides the menu entries without them (hit twice 2026-12-10 — first the missing live
  provider, then, with the provider set, the missing `NSPortName`/`NSSendFileTypes` that
  every working service on this Mac declares; compare via `pbs -dump` or another app's
  `Contents/Info.plist`). **Do not add an `NSSendTypes` UTI entry** (`public.file-url`):
  with provider + port + file types all correct, Finder still hid both entries while that
  key was present (hit again 2026-12-10, 0.12.9) — working services omit it or use legacy
  pasteboard names (`NSURLPboardType`). After
  installing a build that changes them, run `/System/Library/CoreServices/pbs -flush` (no
  `/usr/bin/pbs` on this macOS) and restart Finder (`killall Finder`) — closing a Finder
  window is not enough. The About tab's update check (`UpdateChecker`) is manual-only: one
  GitHub API request when pressed, never on launch.

## Safety rules (never weaken these)

1. **GUI apps do not inherit shell PATH.** `BinaryResolver` searches
   `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `/bin` explicitly. Never use
   `/usr/bin/env magick`.
2. **Never overwrite.** If the destination name already exists (and is not the source file),
   abort and report; change nothing.
3. **Convert to a hidden temp file first** (`.renameconvert-<uuid>.<ext>`) in the same folder,
   verify it exists and is > 0 bytes, then move the original to the Trash
   (`FileManager.trashItem`) and only then move the temp file into place. If that final move
   fails, restore the original from the Trash.
4. **Originals are never deleted permanently** — Trash only. Undo = trash the converted copy and
   move the original back from the Trash.
   Before trashing, the original is renamed to `<clean stem>-original.<real format>`
   (`rc-1.jpg` renamed to `rc-1+min.jpg` → Trash gets `rc-1-original.jpg`, extension taken from
   the file's actual bytes, not from the typed name). This keeps the Trash understandable and
   never looks like the converted file. Name clashes get a number (`rc-1-original 2.jpg`).
5. **Keeping originals** (Settings checkbox or `+keep`) never deletes anything: the original is
   left in place with its real format. When the format really changes (`report.docx` →
   `report.pdf`) it also keeps its clean name — `report.docx`, not `report-original.docx`. The
   `-original` tag is only used when the converted file would take the same name (same-format
   conversions such as `photo.png` → `photo+min.png`) or when the clean name is already taken.
   Undo then removes the converted copy and leaves the original alone.
   **Per-row Undo:** every success record carries its `TrashEntry` paths
   (`undoOriginalPath`/`undoTrashPath`/`undoOutputPath`, persisted with the history), so any
   row can be undone, not only the latest. **Cancellation:** one `CancellationToken` per job
   on the serial work queue, installed on the worker thread by `ConversionRouter`;
   `CommandRunner` polls it in 0.25 s slices and terminates the tool, the speech recogniser
   polls it the same way, and the router re-checks before the original is ever moved — a
   cancelled job discards its temp output and changes nothing.
6. **Loop protection:** `FolderWatcher` debounces 0.3 s, ignores hidden files, `OutputGuard`
   marks produced URLs (10 s TTL), and ordinary renames are ignored entirely — but only when the
   **bytes** already match the new extension (`FileSignature.alreadyMatches`). The extension
   alone is never evidence: the watcher only ever sees the *new* name, so `scan.tiff` renamed
   `scan.pdf` must still be converted. ZIP containers, plain text and ISO-BMFF video are the
   families where the extension is accepted.
   **Unidentifiable bytes are never "already matching"** (fixed 2026-12-01 by the QA pass):
   when `FileSignature.detect` returns nil, the router stays quiet only for targets this app
   cannot write (`.bin`, `.sketch`); for a real target it runs the engine, so a file that is not
   what its name claims fails loudly instead of being skipped. `detect` also reads files shorter
   than 12 bytes (so a 5-byte `todo.txt` still counts as text), and a 0-byte file reports
   "This file is empty (0 bytes). Nothing was changed." Smoke section 11 covers both.
8. **Arrivals are not requests** (fixed 2026-12-01, user hit it): a file that merely lands in a
   watched folder with an extension the app cannot produce (`.json`, `.dmg`, `.pkg`) must be
   ignored silently — `ConversionRouter` returns `.ignored` before any engine is chosen. Without
   this guard every download became a red "cannot produce .json files yet" row. Only names asking
   for a producible format are acted on; genuine mistakes such as `+pdf` still get explained.
7. Ignore browser/OS temp extensions: `.crdownload`, `.download`, `.part`, `.tmp`, `.DS_Store`,
   `.filepart`, `.partial`.

## Filename conventions

- `name.ext` → ordinary rename, no conversion.
- `name.<newExt>` → convert to `newExt` (e.g. `photo.heic` renamed `photo.jpg`).
- `name+modifier+modifier.ext` → convert **and** clean the name to `name.ext`.
  Modifiers are lowercase, `+` separated, before the extension.
- Milestone 1 image modifiers: `min` (strip metadata + aggressive compression) and a bare
  number `1–100` (quality, e.g. `photo+80.jpg`). Multi-page inputs use `[0]` (first frame).
- `-auto-orient` is always applied so EXIF-rotated photos come out upright.
- A **format is never a modifier**. `note+pdf.docx` is rejected with a hint ("+pdf is a file
  format, not a modifier"); the target belongs in the extension (`note.pdf`, `note+keep.pdf`).
  This is a deliberate guard for the most common novice mistake — keep it.
- `+keep` leaves the original next to the converted file instead of trashing it (same effect as
  the Settings checkbox, for one file). It keeps its clean name when the format changes
  (`report.docx` next to `report.pdf`); `-original` is only added when the names would collide.
- Media modifiers (M2): `mute` (drop the audio track), `5mb` / `500kb` / `1.5gb` (keep the file
  under that size — two-pass libx264, retried with a lower bitrate up to 3 times), `720p`
  (scale to that height, width follows). Audio targets always drop the video stream.
- OCR (M3): an image renamed to `name+ocr.txt` (or `.md`) is read with Apple Vision and the text
  is written out. Requires the `ocr` modifier; without it the app explains how to add it.
- **Routing is by source bytes, not the target name** (`ConversionPlanner`). `FileSignature`
  recognises jpg/png/tiff/webp/gif/bmp/pdf/zip/heic/avif/heic-family/mp4/mov/m4v/mkv/webm/avi/
  wav/mp3/m4a/flac/ogg/aac, plus `text` for anything that decodes as UTF-8 without NULs. That is
  what lets one `.png` be a photo, a scan, a video frame or a page of text.
- **Cross-kind pairs that work (2026-12-01):** photo → `.docx/.odt/.rtf/.html/.epub/.tex` (pandoc
  embeds the picture); text or document → any picture format (pandoc typesets a one-page PDF,
  `PDFEngine` refuses if the text needs more than one page, then ImageMagick renders it);
  video → `.jpg/.png` (first frame via ffmpeg); PDF → `.txt/.md/...` (PDFKit text extraction,
  zero extra tools). `.ogg` is encoded with **libopus** — this ffmpeg has no libvorbis.
- **A photo renamed to `.pdf` goes through ImageMagick + PDFKit**, not pandoc (`photo.jpg` →
  `photo.pdf` is a one-page PDF; `-auto-orient` applied). `PDFEngine.pagesToPDF` renders one PDF
  per frame and merges them with PDFKit, because ImageMagick's PDF writer on macOS only emits the
  first frame — so a multi-page TIFF keeps every page. The router picks the engine from the
  *source* bytes: an image can never reach pandoc. An image renamed to a Word/RTF/HTML name is
  refused with "A photo cannot become a .docx file — use .pdf…", and an image → `.txt` without
  `+ocr` keeps the `+ocr` hint. Fixed 2026-12-01 after the user hit it (jpg → pdf failed with an
  XeTeX "invalid character" error from pandoc trying to read JPEG bytes as text).
- Documents (M3): any doc target (`.md`, `.docx`, `.odt`, `.rtf`, `.html`, `.epub`, `.tex`,
  `.txt`, `.pdf`) goes through pandoc. Because the file already carries the *new* extension, the
  reader format is sniffed from the bytes and passed with `-f`; never trust the extension.
- **Simple office documents → `.pdf` are printed by macOS, not LaTeX** (`RichTextPDFEngine`,
  fixed 2026-12-01 after the user found a 60 pt Times title turned into 10 pt Latin Modern).
  `NSAttributedString` reads the document, `NSPrintOperation` writes a paginated PDF in a child
  process (`--render-pdf`), so the document's fonts, sizes, alignment, paper size and margins
  survive. AppKit drops pictures, footnotes, endnotes, equations, text boxes, tracked changes and
  headers/footers, so `canRender` inspects `word/document.xml` / `content.xml` (or the RTF/HTML
  text) and those documents still go through pandoc: content matters more than styling. The same
  choice is used for document → picture (`PDFEngine.pageImage`), which still enforces one page.
- **PDF output needs a LaTeX engine** (pandoc cannot write PDF by itself). `DocumentEngine.pdfEngine()`
  probes `tectonic`, `xelatex`, `lualatex`, `pdflatex`, `wkhtmltopdf` and passes the first one found
  as `--pdf-engine`. If none exists the conversion fails with a clear message plus
  `brew install tectonic` — the original is untouched. Do not silently fall back to another format.
  **tectonic 0.17.0 is installed on this Mac** (2026-12-01). Its first run downloads its TeX
  bundle: measured **3 m 29 s** for a docx→pdf; the next one took **1.3 s**. `AppState.workingNote`
  warns about the first run. `ConversionRouter.realFormat` (from `DocumentEngine.contentExtension`)
  drives both the Trash name and the `DOCX → PDF` label.

## Engine gotchas (learned 2026-12-02)

- **ImageMagick trusts the extension first.** For coders whose magic is ambiguous it refuses a
  renamed file: `favicon.ico` named `.png` failed with "improper image header". `ImageEngine.
  inputArgument` prefixes `ico:`, `svg:` or `psd:` when `detected` says so — keep that when adding
  formats.
- **SVG is drawn by `rsvg-convert`** (librsvg, approved by the user), never by ImageMagick's own
  SVG coder, which silently drops `<text>`. `BinaryResolver.rsvgPath()` finds it.
- **`[0]` is wrong for multi-frame sources that must keep every page.** `ImageEngine.
  inputArgument(firstFrame: false)` is used by `PDFEngine.pagesToPDF`; otherwise multi-page
  TIFF → PDF loses pages (this regression was caught by smoke check 11).
- **GIF output needs a palette pass** (`palettegen`/`paletteuse`); plain `-f gif` mutes colours.
  A video renamed `.gif` must animate, not take a still frame.

- **Audio modifiers (0.2.2):** `+128kbps` / `+96k` sets a lossy bitrate (8-320) for MP3, M4A,
  AAC and OGG. `+min` is *relative to the source*: one rung down the ladder 96 → 80 → 64 → 48 → 32
  (stereo stops at 48, mono at 32), verified in bytes and retried one rung lower if the result did
  not shrink; at the floor it refuses with a plain message instead of growing the file. **Upscaling is refused** in `MediaEngine.audioRefusal` when
  the requested bitrate exceeds the source (ffprobe, in bps — convert to kbps before comparing).
  Lossless targets (WAV/FLAC/AIFF) reject a bitrate with an explanation. Refusals set
  `EngineRun.message`, which `ConversionRouter` puts in the row instead of "exit code 1".

## Batch 2 notes (2026-12-02)

- **Source-only formats** live in `MediaEngine.readableVideo` (wmv, flv, ts) and
  `MediaEngine.readable`; `videoTargets` stays the writable list. The planner's `isVideo` checks
  both sets. **WMV is testable locally**: FFmpeg's muxer is named `asf` (not `wmv`), and this
  build has `wmv2`/`wmav2` encoders, so `ffmpeg -c:v wmv2 -f asf out.wmv` builds the sample.
  Smoke section 15 covers the round trip; the original lands in the Trash as `-original.wmv`.
- **Opus**: `OpusHead` at offset 28 inside an Ogg page — the OggS check must return
  `?"opus":"ogg"`, otherwise every `.opus` is reported as OGG and its Trash copy is misnamed.
- **Legacy `.doc`** is the OLE magic `D0 CF 11 E0`; `LegacyDocEngine` converts to RTF with
  `/usr/bin/textutil`, then reuses Pandoc or the macOS text engine for PDF.
- **ipynb** is JSON containing `nbformat` and `cells`; it must be detected before the plain-text
  rule. RST/Org are only *targets*: after a rename they are indistinguishable from Markdown.
- `SettingsView` now has four tabs: Folders, Formats, Tools, About (`FormatsView.swift`).

## Out of scope — user decision 2026-12-02
Do not propose or build these again unless the user explicitly reopens them:

- real-world WMV9/VC-1 samples, DRM-protected files, and WMV as an output format;
- camera RAW (DNG/CR2/NEF/ARW) — needs darktable;
- Apple Pages/Keynote/Numbers — needs fragile AppleScript automation;
- spreadsheets, archives, fonts, 3D models, email and config formats.

The suite is considered complete. The next work is a **user-reported bug**, not more
coverage. If one appears: reproduce it, add the failing check, fix, re-run.

**Approved for later (user-confirmed 2026-12-10, after the current feature queue):** a Finder
Sync extension (watched-folder badges and a RenameConvert submenu inside Finder) — real work:
a second target assembled and signed by `build_app.sh`. **Explicitly not wanted:** UI
localisation — the interface stays English.

The **pairing matrix** (`Tests/matrix_test.sh`) is the wide net: 43 real sources × 36 targets =
**1,548 pairs**, every one checked against the bytes that came out. Run it after any change to the
planner, the engines or the format lists — it catches what a hand-written check will not.

## Video upscaling policy (2026-12-02)

- `MediaEngine.videoHeight` (ffprobe) feeds a guard in `MediaEngine.convert`: a requested height
  greater than the source is refused unless `modifiers.contains("force")`. The refusal sets
  `EngineRun.message`, so the row explains itself.
- **`+force` is the only override.** Do not remove the guard or make it silent: the whole point
  is that a bigger file must be asked for deliberately.
- Images still clamp silently (`+1200px` never enlarges); audio refuses without an override.
  Keep those three behaviours distinct and documented.

## ISO-BMFF renames and `+min` (2026-12-05)

- **`mp4` / `mov` / `m4v` are no longer one "already matching" family.** `FileSignature.alreadyMatches`
  needs the exact format now, because the sniffer knows the `ftyp` brand. A `.mov` renamed `.mp4` is
  a container change, not a no-op: `ConversionPlanner` sends it to `MediaEngine.remux`
  (`-map 0:v -map 0:a? -map 0:s? -c copy -movflags +faststart`) and the engine refuses if the
  output brand is not the one the name asks for. Measured 2026-12-05: a 335 KB QuickTime file became
  `ftypisom` with the same streams in under a second; ProRes → MP4 fails with a sentence naming
  +720p. **`-map 0` is wrong here** — a timecode track makes the MP4 muxer refuse the whole file.
- **`+min` on video** = half the current file size through the existing two-pass size loop, same
  resolution. Below `MediaEngine.minVideoKbps` (120 kbps for the picture) it refuses rather than
  producing mush. The size loop now *fails* when the promise is missed (it used to return success
  with a bigger file); `+5mb` gets the same honesty. Audio bits are reserved only when the source
  really has a sound track (`hasAudioStream`), so a silent screen recording is not refused for a
  phantom 64 kbps.
- **`+min` on audio** = one rung down 96 → 80 → 64 → 48 → 32 (stereo floor 48, mono 32), chosen
  from the source's bitrate, verified in bytes, with one lower retry. At the floor it refuses with
  a plain sentence. Explicit `+128kbps` and `+2mb` still win.
- **A frame, a GIF, text or a Word document is not a place for `+min`:** `clip+min.jpg`, `.gif`,
  `movie+min.txt`, `sound+min.txt` and `photo+min.docx` are refused by name rather than silently
  ignored. A **photo becoming a PDF does honour `+min`** — `PDFEngine.pagesToPDF` takes the
  modifiers and writes quality 78 plus `-strip` (measured 66,291 → 50,129 bytes).

## Sound feedback (2026-12-05)

- **Glass = success, Basso = failure**, played in `AppState.apply` for a single file and at the end
  of a folder batch (any failure wins, even when other files converted). Basso is the low macOS
  alert; do not replace it with another success chime — the point is telling them apart by ear.

## ZIP / Office notes (2026-12-02)

- `DocumentEngine.zipFormat` now also returns `xlsx` (`xl/workbook.xml`) and `pptx`
  (`ppt/presentation.xml`); `FileSignature.alreadyMatches` compares that subtype to the target
  instead of accepting the whole ZIP family.
- `FileSignature.refusal` takes the source URL and refuses spreadsheets, decks and plain
  archives with a sentence the user can act on. Keep those messages specific.
- Legacy `.xls`/`.ppt` are OLE like `.doc`, so they reach `LegacyDocEngine` and fail there with
  "may not be a Word document". Acceptable; distinguishing OLE streams is not worth it yet.

## Gotchas from the Forge comparison (2026-12-03)

- **`URL.resourceValues(forKeys: [.fileSizeKey])` is cached per URL.** Anything that rewrites a
  file in place and re-measures it must use `FileManager.attributesOfItem`. `BackupManager.fileSize`
  now does.
- **The smoke suite's `check()` helper must exist.** It was called twice without ever being
  defined; the shell printed nothing and the assertions vanished. If a check seems to pass
  suspiciously quietly, verify the helper exists.
- **Stale binaries from mtime skew and concurrent builds (hit 2026-12-10).** Editing tools can
  leave source mtimes older than build outputs, so SwiftPM skips recompiling "changed" files
  and suites pass on old code (a whole `--formats` CLI case was missing from the binary while
  the suite stayed green). After edits, `touch` the edited `.swift` files before building,
  never run two `swift build`s at once (backgrounded shells keep building — check
  `pgrep -lf swift` first), and when behaviour looks stale verify the binary itself
  (mtime, `strings | grep` for the new symbol) before debugging the code.
- **CI** (`.github/workflows/build.yml`) installs the five engines with Homebrew and runs the
  suite. Local builds are authoritative (2026-12-10): it runs on pull requests and manual
  dispatch only — never on pushes or release tags — with concurrency cancellation.
- **The pairing matrix runs in its own workflow** (`.github/workflows/matrix.yml`), manual
  dispatch only since 2026-12-10 (all autoruns disabled at user instruction — local builds are
  authoritative), not on a schedule and not on every push, because 1,548 pairs is far slower than
  the smoke suite. It also **fails if the committed
  `docs/CONVERSIONS.md` no longer matches the measurements**, which is what stops the tables from
  drifting away from what the app does. Run the matrix locally before any release that changes
  the planner, an engine or the format lists.
- **DiskSpace**: refuses when free space < max(64 MB, 4× source). Deliberately generous; the
  failure message names both numbers.

## Modifiers: validation and shortcuts (2026-12-03)

- **A modifier is an instruction.** `ModifierRules.refusal` runs in `ConversionPlanner.makePlan`
  right after `FileSignature.refusal`, so a wrong-kind or unknown modifier is refused as a row and
  nothing is written. It classifies tokens into quality (1–100), pixels (`px`), percent (`%`),
  height (`NNNp`), size (`kb`/`mb`/`gb`), bitrate (`kbps`/`k`) and the named words, then checks
  them against `picture` / `video` / `audio` / `document` / `pdf`.
- Messages name the alternative: `+1080p` → `+1200px` or `+50%`; `+1200px` on video → `+720p`;
  `+mute` on a picture → "a picture has no sound"; quality on audio → `+128kbps`.
- Typos use Levenshtein distance ≤ 2 against real names and sample shaped tokens; `+privacyy`
  suggests `+privacy`, `+1200pm` suggests `+1200px`. **Do not loosen this to a silent pass**: the
  old behaviour re-encoded the file and reported success while doing nothing asked.
- `+ocr` is only valid when the target is `txt`/`md`; otherwise the message gives the exact name
  (`name+ocr.txt`).
- **`+privacy` is checked against the result, not the label.** The router looks at the extension
  that will be **written** (`parsed.typedExtension`, not `target`) and at the **source's** kind:
  a picture result must be in `MetadataScrubber.supported` (jpg/jpeg/png/tiff/tif/heic/webp/avif/gif,
  plus bmp/ico which are checked rather than rewritten), a document result in
  `DocumentScrubber.supported`, a sound or video result in the media targets. `heif` is
  deliberately absent: it canonicalises to `heic`, but `CGImageDestinationCreateWithURL` cannot
  open a `public.heif` destination, so it used to encode the picture and then fail with a vague
  error. A photo→PDF/DOCX embeds the original bytes; those cases used to be labelled "privacy"
  and are now refused. **The router guard and `ModifierRules` must agree** — keep them in step.
- Documents **are** scrubbed now — see "Document privacy (2026-12-03)" below. The old rule
  ("pictures only") is gone; do not restore it.
- **`PresetStore`** reads `name = +mod+mod` lines from `UserDefaults` suite
  `com.param.renameconvert` key `modifierPresets`, expands up to four nested levels and stops on a
  cycle. `RENAMECONVERT_PRESETS` overrides the text for QA so the suite never touches the user's
  saved shortcuts.
- **Defaults are fallback, not fill-in**: if the key is absent, `defaultText` is shown
  (`web-ready = +1200px`, `share = +1200px+privacy`, `email = +2mb`, `podcast = +128kbps`).
  If the key exists but is empty, the user deleted them on purpose and nothing is offered.
  **Restore defaults** removes the key, so future default changes flow through.
- The editor validates every line (`PresetStore.problems`): missing `=`, bad name characters,
  reserved modifier names, format names, and misspelt modifiers (via `ModifierRules.isKnown`).
  A duplicate name is reported; the later line wins. **Do not turn these into silent skips** —
  the whole point is that the box shows what will actually work.
- `--presets` prints the active list plus skipped lines (exit 1 when any line is bad);
  `--presets defaults` prints the built-ins deterministically, so the suite is unaffected by a
  user's edits.
- Shortcut names cannot be a built-in modifier or any `ConversionRouter.allFormats` entry — that
  keeps `+pdf` meaning "wrong place for a format" instead of silently becoming a resize.
- Expansion happens in `ConversionRouter.process` before the same-extension/ignore rule, in
  `FolderPlan.parse` for folders, and is printed by `--parse`.
- UI: `FormatsView` has a small text editor (`PresetEditor`, a `@StateObject` — still no `@State`).

## Folder conversion (2026-12-03)

- `FolderPlan.parse` accepts only picture modifiers in a folder name (`min`, `privacy`, quality
  1–100, `px`, `%`, `kb`, `mb`). A format token such as `jpg` is refused: folders hold mixed kinds.
- `FolderJob.run` walks the files directly inside (never subfolders), skips hidden, skips names
  that already carry modifiers, skips anything `FileSignature.detect`/`ImageEngine.readable` does
  not call a picture, and caps at **100** files (the rest are counted in a `note:` line).
  A failed picture is counted, never stops the batch.
- `ConversionRouter.process(..., extraModifiers:)` and `ParsedFilename.adding(_:)` merge the
  folder's instructions onto each file, so every existing long-format rule still applies.
- The folder is renamed to its clean stem only when `converted > 0` and the target name is free.
  **A watched root is never renamed** — that would invalidate its watcher path; the pictures are
  still converted. This is the only case where the modifier is not consumed.
- `FolderWatcher` tracks subfolders separately (`knownFolders`, `listFolders`), so an ordinary
  new folder (no `+`) is ignored and a package (`*.app`, `*.photoslibrary`) is never treated as
  one. `AppState.enqueueFolder` runs on the same serial `workQueue` as single files.
- `--folder <path>` is the headless path used by the suite. Watcher path verified by hand on the
  built bundle (folder renamed → image resized → original in Trash → folder renamed back).

## Packaging (2026-12-03)

- Settings → Tools lists **six** tools: magick, ffmpeg, pandoc, tectonic, librsvg, ghostscript.
  `ExternalTool.ghostscript` uses the binary name `gs`; its row has a Download button like the rest.
- `Scripts/make_dmg.sh` builds `build/RenameConvert-<version>.dmg` from `build/RenameConvert.app`
  (run `./build_app.sh` first). Staging: app, `Applications` symlink, `Open Me First.txt`.
  `hdiutil create -fs HFS+ -format UDZO`.
- The script **verifies its own output**: mounts it read-only, checks the executable, the symlink
  and the note, runs the app's `--tools` from inside the image, verifies the signature, detaches.
  A failure stops the build. The suite and CI both run it.
- No custom Finder background or icon positions: that needs AppleScript automation of Finder,
  which is not reliable on CI. The plain layout is deliberate.

## Privacy metadata (2026-12-03)

- `MetadataScrubber` runs after ImageMagick, because ImageMagick cannot delete one EXIF tag —
  `-set exif:x ""` and `+set` do nothing; only `-strip` works, and it also removes the ICC profile.
- **`CGImageDestinationCopyImageSource` filters, it does not replace.** Pass a *fresh*
  `CGImageMetadata` containing only the tags to keep: those survive, everything else is dropped,
  and the compressed pixels are copied through (verified: zero differing pixels). Editing a
  mutable copy of the source metadata does not work — the original block reappears.
- **PNG ignores all of it.** Its `eXIf` chunk is copied verbatim; ImageIO's PNG writer also
  ignores metadata passed to `AddImageFromSource`. `stripPNGChunks` removes `eXIf`, `iTXt`,
  `tEXt`, `zTXt`, `tIME` by hand and copies `IDAT`/`iCCP` byte for byte. Consequence: a cleaned
  PNG keeps no camera settings — documented in README and the Formats tab.
- **AVIF cannot be rewritten**: `OSStatus 2 — image type 'public.avif' is not supported for
  lossless metadata modification`. WebP cannot be written by ImageIO at all. Both are refused
  before conversion starts, and the message names the formats that do work.
- ImageMagick's **TIFF writer drops EXIF entirely**, so TIFF has nothing to keep; the scrub is a
  no-op there rather than a failure.
- The guard sits at the top of `ImageEngine.convert` so a refused format does no work.
- Test fixture: **generated**, not committed — `Tests/make_gps_fixture.py` writes a JPEG with
  camera make/model, author, dates, exposure settings and GPS (it used to be a Nikon sample from
  `ianare/exif-samples`, which carries no licence, so it could not ship in a public repo). ImageMagick's
  `-set exif:` does **not** persist these tags here, so the APP1 block is written by hand; both
  `make_fixtures.sh` and the smoke suite call the same script. Assertions use
  `magick identify -verbose`, so the check is independent of the code that wrote the file.
- **Container formats (2026-12-03, second pass).** WebP, AVIF and GIF cannot be rewritten by
  ImageIO at all, so `MetadataScrubber` does wrapper surgery and the pixels are byte-identical
  (asserted with `magick compare -metric AE` = 0):
  - **WebP**: RIFF walk; `EXIF`/`XMP ` chunk ids → `JUNK` with the payload zeroed, and the matching
    `VP8X` flag bits (`0x08`/`0x04`) cleared. Chunks pad to an even length — keep that when walking.
  - **AVIF**: the Exif data is an ISO-BMFF *item* in `mdat`; its ID comes from `iinf`/`infe` and its
    bytes from `iloc` (version-aware: item_ID 2 or 4 bytes, optional construction method, sizes from
    the two size nibbles). Zeroing the bytes alone leaves readers reporting an empty Exif profile,
    so the `infe` item **type** is also renamed to `zzzz`. `uuid` Exif/XMP boxes (other writers) are
    emptied too. Never resize a box — every offset in the file depends on them.
  - **GIF**: walk the block stream; zero the `XMP DataXMP` app identifier and any comment extension
    payload. **`NETSCAPE2.0` must be left alone** or the animation stops looping.
  - Every container scrub writes a neighbour copy, proves it still opens
    (`CGImageSourceGetCount`/properties), then swaps it in. `rewritten` = jpg, jpeg, png, tiff, tif,
    heic, webp, avif, gif. `heif` stays out (ImageIO cannot open a `public.heif` destination).
  - **`noMetadata` = bmp, ico** — formats with no field for EXIF/XMP/IPTC/comment at all (a BMP
    header is sizes and colour info; an ICO is a directory of such pictures). `supported` is
    `rewritten ∪ noMetadata`. For these `scrub` rewrites nothing and only runs `verify` (decode +
    `leak`), so `+privacy` is accepted and still checked. **Do not add them to `rewritten`** —
    ImageIO cannot create a `.bmp`/`.ico` destination here. A BMP may carry an ICC profile under a
    V5 header; that is colour, not identity, and stays.

## Document privacy (2026-12-03)

- `DocumentScrubber.supported` = **pdf, docx, odt, epub, rtf, html/htm**. `textTargets`
  (txt/md/markdown/rst/org/tex/ipynb) are "nothing to remove" — a conversion to them cannot carry
  the source's properties, and `+privacy` on a text file says so rather than doing nothing.
- **PDF is edited in place, byte-length preserving.** `/Info` and `/Metadata` references are
  overwritten with spaces; the referenced objects become `n 0 obj\nnull\nendobj` padded with
  spaces; `/ID [ ... ]` is blanked. Every xref offset stays valid and the old bytes are gone, not
  just unreferenced. Embedded JPEGs are found through `/DCTDecode`, walked segment by segment, and
  **APP1 (EXIF/XMP) and APP13 (IPTC) markers are flipped to COM (`0xE1/0xED` → `0xFE`)** — decoders
  skip COM, and no length changes. This is how `photo+privacy.pdf` and `photo+privacy.docx` are now
  clean; before, the embedded picture kept its GPS.
- **ZIP-backed documents are unpacked, edited and repacked with `/usr/bin/zip`.** ODF and EPUB get
  `mimetype` stored first (`zip -0` then `-r -x mimetype`) because readers require it. The repack is
  checked with `unzip -t` before it replaces the original. **Do not skip the integrity check.**
- docx: `docProps/` and `word/people.xml` are deleted; their `<Override>` in `[Content_Types].xml`
  and `<Relationship>` in `_rels/.rels` are removed too; `w:author`/`w:initials`/`w15:author` are
  stripped from every part (comments, tracked changes); `word/media/*` pictures go through
  `MetadataScrubber`.
- odt: `meta.xml` is replaced with an empty `<office:meta/>`, `settings.xml` (printer name) and
  `Thumbnails/` are deleted, `Pictures/*` scrubbed. epub: `dc:creator`/`dc:contributor`/`dc:date`
  removed from the `.opf`, iTunes/Calibre leftovers deleted, pictures scrubbed. rtf: the `{\info}`
  and `{\*\revtbl}` groups are removed with a brace/escape-aware scanner (`\{`, `\}`, `\'hh`).
  html: `<meta>` tags naming an author, generator or creator are removed.
- **The router guard is about the result, not the label.** Picture source: target must be
  `MetadataScrubber.supported` or `DocumentScrubber.supported`. Document source: clean document,
  clean picture, or plain text. Both `ModifierRules` and the router enforce it — **keep them in
  step**; forgetting `MetadataScrubber.supported` in `ModifierRules` is exactly what made
  `page+privacy.jpg` fail while the router allowed it.
- After a conversion the router scrubs again when the plan's engine did not (a picture rendered
  from a PDF, a document written by pandoc). `plan.engine != ImageEngine/DocumentScrubber` is the
  guard against doing it twice.
- A picture that is *becoming* a document is allowed and verified: PDF/JPEG markers, docx media.
- **Second pass (2026-12-03).** PDFs also lose a *copy* of a personal key that `/Info` does not
  point at: `blankStringValues` walks for `/Author`, `/Creator`, `/Producer`, `/Title`, `/Subject`,
  `/Keywords`, `/CreationDate`, `/ModDate` and blanks the value only (string, hex string or name),
  same length. `blankReferences` now also handles an **inline** dictionary value
  (`/PieceInfo << ... >>`), which the object-reference path missed. Also blanked: `/PieceInfo` and
  `/Thumb` references **and** their objects, the trailer `/ID`, and an uncompressed XMP packet no
  `/Metadata` points at (`blankXMPPackets` skips a packet with `/FlateDecode` in the 2 KB before it,
  because blanking a compressed stream would corrupt it). `scrubPDF` now reopens the result with
  PDFKit and refuses if it will not load.
- docx also drops `w:attachedTemplate`, `w:template` and any `Target="file:..."` relationship;
  odt blanks `dc:creator`/`dc:date` inside `content.xml` (tracked changes); rtf's scanner also
  removes the `template` group; html removes a "saved from url" comment.
- Test fixture for all of it: the suite builds a hand-written PDF (python3, real xref) that holds a
  name in every one of those places, and asserts each marker is gone and `pdfinfo` still opens it.

## Speech to text (2026-12-03)

- `SpeechEngine` uses `SFSpeechURLRecognitionRequest` with
  **`requiresOnDeviceRecognition = true`, always** — without it the framework uploads the recording
  to Apple whenever the local model is missing. `supportsOnDeviceRecognition` is checked *before*
  asking for permission, so a language that would have to go to a server never raises a dialog.
- Permission: `NSSpeechRecognitionUsageDescription` is written by `build_app.sh`; the app asks on
  first use. A bare CLI binary has no bundle identity, so **it does not prompt** — it reports the
  current answer. `RENAMECONVERT_SPEECH_PROMPT=1` forces a request; `=0` never asks (QA).
  `RENAMECONVERT_SPEECH_FAKE=<text>` replaces recognition entirely, so routing and the written file
  are testable without the dialog.
- `RENAMECONVERT_SPEECH_LOCALE` pins the language. Otherwise the system locale is used if its model
  is on this Mac; else the same language in another region (`en_IN` → `en_US`); else refuse with the
  installed list from `--speech languages`.
- One recognition at a time (an `NSLock`): a batch otherwise answers most files "No speech
  detected". Partial results are accumulated stretch by stretch, so a long recording is not reduced
  to its last minute. Timeout `min(max(2×duration, 30s), 600s)` because silence otherwise hangs.
- Silence is `kAFAssistantErrorDomain` 1110, which has no name in the SDK.
- Routing: a media source with a txt/md target is a transcription (`FileSignature.refusal` takes a
  `transcribes:` flag so the "sound cannot become a document" rule steps aside). `+transcribe` is
  accepted and named in the modifier rules; `+ocr` on a recording points at the `.txt` name instead.
- **The recogniser opens the file by its extension.** Handing it `talk.txt` (which really holds M4A)
  is answered `Speech recognition failed on talk.txt: Cannot Open` — for every format and language.
  `stageCopy` copies the source to a temporary file named with its *real* format (`FileSignature
  .detect`) and recognises that; the copy is deleted afterwards. **Never pass the source URL
  straight to `SFSpeechURLRecognitionRequest`** — the name is always a text extension here.
- **The time budget is measured from the staged copy, never the requested name (fixed 2026-12-10).**
  `timeBudget(for:)` on `talk.txt` fails with "Cannot Open" for MP3 bytes, so the duration read
  returned 0 and every recording needing >30 s of processing timed out at the floor — short suite
  samples never showed it. A timeout now returns what was heard with `EngineRun.note` marking the
  transcript incomplete, instead of discarding it.
- **The transcription language is a user choice, not just the system locale (picker added
  2026-12-10).** Priority in `SpeechEngine.resolveLocale`: `RENAMECONVERT_SPEECH_LOCALE` env pin (QA),
  then a per-file language modifier (`+hindi`, `+hi-in`, `+en` — `SpeechEngine.resolveModifierToken`,
  installed locales cached 60 s; a recognised-but-uninstalled language is refused by name listing
  the installed ones), then the saved Settings → Tools picker choice (`speechLocale` defaults key,
  only while its model is installed), then automatic (system, else same-language first). There is
  no automatic per-file detection — the recogniser is built for one locale. Measured 2026-12-10 on macOS 27.2.1:
  speech on-device models = en-ID/en-IN/en-PH/en-SA/en-US/hi-IN/hi-IN-translit/zh-CN (8 of 62
  offered); Vision OCR auto-detects 33 languages (incl. hi-IN/mr-IN). Full lists in
  `docs/LANGUAGES.md`.
- **Partial results are revised snapshots, not appends.** A punctuation/wording revision ("you" →
  "you,") breaks the prefix chain; `SpeechEngine.revises` treats a snapshot as a revision (replace)
  when it keeps ≥80% of the length and shares a ≥20-char common prefix or suffix, otherwise as a new
  stretch (append). The old prefix-only merge restarted the whole transcript at every revision.
- **Permission and ad-hoc signing.** TCC keys speech recognition to the code signature, and this app
  is ad-hoc signed, so **every rebuild invalidates a previous grant** — the app has to be allowed
  again after a code change.
- **The crash was not an app bug — it was macOS refusing a prompt it could not ask.**
  `termination.namespace = "TCC"` and `__TCC_CRASHING_DUE_TO_PRIVACY_VIOLATION__`: macOS attributes
  a permission prompt to the process that *started* the app. A binary executed from a terminal is
  attributed to Terminal, whose Info.plist carries no `NSSpeechRecognitionUsageDescription`, so
  macOS **kills the app** (exit 134) instead of asking. Measured with a probe bundle and a
  four-way launch matrix: direct exec → **crashed**; `open -a`, `open <path>` and Finder → **no
  crash**, and the prompt appeared and was answered.
- **The signal is `__CFBundleIdentifier` in the environment.** macOS leaves the launching app's
  bundle identifier there: the app's own (`com.param.renameconvert`) when macOS started it, the
  terminal's (`com.apple.Terminal`) when a shell did. `SpeechEngine.promptSafety` compares it with
  `Bundle.main.bundleIdentifier` and refuses **before** asking, with a sentence saying what to do
  instead. **Keep this check in front of every `requestAuthorization` call** — including the
  `RENAMECONVERT_SPEECH_PROMPT=1` QA switch, which used to be the way to crash the app on purpose.
  `TERMINAL_PROGRAM` is *not* a signal: `open -a` inherits it too.
- **The in-app button (Settings → Tools → Apple Speech).** The app's own dialog first ("Allow speech
  to text?"), then macOS's one-time prompt; "Not now" backs out with nothing changed. Once macOS has
  answered, the button becomes "Open System Settings…". The wording lives in
  `SpeechPermissionSummary` (pure functions, so the suite can check all four states without ever
  being granted the permission); the state lives in `SpeechPermissionModel`.
- QA switches for the permission-gated path: `RENAMECONVERT_SPEECH_PROBE=<file>` makes `--speech`
  write the app's own answer (status + language + whether it may ask) to a file;
  `RENAMECONVERT_QA_LOG=<file>` appends every conversion row. Pass them with `launchctl setenv`
  before `open -a`, and unset afterwards.
  Verified end-to-end this way: `rc-speech-final.txt` (M4A bytes) → `The quick brown Fox jumps over
  lazy dog`, original to the Trash as `rc-speech-final-original.m4a`.

## Sound and video privacy (2026-12-03, v0.9.0)

- **`+privacy` on a sound or video file copies the streams and drops the tags**:
  `ffmpeg -map 0 -c copy -map_metadata -1 -map_metadata:s -1 -fflags +bitexact`. The picture and
  the sound come out **bit for bit identical** (the suite compares `framemd5` and the audio MD5).
  `-fflags +bitexact` is what removes ffmpeg's own name (`©too`, the ID3 encoder frame).
- **The copy is only possible when the target can hold the source's streams.** `sameContainerFamily`
  allows the same extension and the ISO-BMFF families (mp4/mov/m4v, m4a/aac); anything else is
  converted with the tags dropped instead. **The real format decides, not the typed name** — the
  planner passes `detected` into `MediaEngine.convert`, because a file named `.mkv` may hold an
  MP4.
- **If the copy fails, the app falls back** to the ordinary conversion with every tag dropped, so
  the promise about the metadata holds either way. The row says which happened: `EngineRun.note`
  is *"tags dropped, streams unchanged"* or *"tags dropped, streams re-encoded"*, and the router
  appends it to the success row.
- `-map_metadata -1` removes the global tags; `-map_metadata:s -1` removes the per-stream ones
  (a `handler_name` can name the phone). The `©xyz`/location tag goes with them.
- **What stays is inside the bitstream**, not in the metadata: the `avcC` box of an H.264 track
  holds the libx264 version, the LAME header of an MP3 frame holds the encoder string, and
  Matroska always writes a "writing application" field. Those name the software, not the person,
  and cannot be changed without re-encoding. Say so in the docs; do not promise more.
- `+privacy` on a sound or video is refused when the *result* is something else (a `.txt`, a
  document) — the router guard and `ModifierRules` both say so, and they must agree.
- **The `--privacy-check <file>` hook works on a copy** (in the temporary folder, never beside the
  user's file) so it can never change anything. It is the only way to reach `MetadataScrubber`
  directly, because every conversion path writes a new file first.
- The **PNG-payload ICO** fixture is built by hand in the suite (python3: a 6-byte ICONDIR, one
  16-byte directory entry, then the PNG). ImageIO *does* report the PNG's EXIF through an ICO, so
  the `noMetadata` → `leak` refusal branch is reachable after all — and is now covered.

## Testing notes — Trash cleanup (2026-12-03)

- The suite deletes only the originals it created, with
  `find "$HOME/.Trash" -maxdepth 1 -type f -name '*-original*' -Bnewer "$STAMP" -delete`.
  **`-newer` does not work**: moving a file to the Trash preserves its original modification time,
  so every run used to leave its residue behind (180 files had piled up before this was found).
  Birth time (`-Bnewer`, = `-newerBm`) is the moment it entered the Trash.
- The suite covers one check it may have to skip on a machine where Speech Recognition has not been
  granted: the real transcript. Routing, the written file, the Trash name and the refusals are
  always checked (with `RENAMECONVERT_SPEECH_FAKE`). The real recognition and the staging copy are
  verified through the app with `RENAMECONVERT_QA_LOG`, not from the command line, because the
  command line has a different TCC identity.

## Testing notes (2026-12-02)

- **`FileSignature.alreadyMatches` now takes the source URL.** Plain text covers several real
  formats: HTML (`<html`), RTF (`{\rtf`) and TeX (`\documentclass`) are detected from the bytes,
  because the extension alone cannot be trusted. `txt`/`md`/`markdown` stay lenient.
- **Ogg and Opus are the same container family** in `accepts`; writing `.ogg` produces Opus.
- **The smoke suite owns its Trash.** It stamps the start time and deletes only `*-original*`
  entries newer than that stamp; anything already in the Trash is left alone.
- **Section numbering is 1/25 ... 25/25**; keep it when adding sections (renumber the rest).

## Folders (multi-folder watching)

- `FolderCatalog` lists Desktop, Documents, Downloads, Movies, Music, Pictures and stores the
  ticked paths in `UserDefaults` key `watchedFolderPaths` (migrates the old single
  `watchedFolderPath`). Settings shows them as checkboxes; `Other Folder...` adds anything else.
- `AppState` keeps one `FolderWatcher` per ticked folder (`watchers` dictionary, keyed by path),
  all sharing one `OutputGuard`. `syncWatchers()` diffs wanted vs running.
- Per-folder failures land in `folderErrors`; `watcherError` joins them for the UI/report.

## Milestones

- **M1 (built):** watcher, parser, backup, binary resolver, ImageEngine
  (JPG/PNG/WebP/HEIC/TIFF/GIF/BMP/AVIF), full menu bar + settings UI, smoke test.
- **M2 (built):** MediaEngine — FFmpeg video/audio, `+mute`, `+5mb`, `+720p`.
  FFmpeg runs with `-loglevel error -nostdin` so stderr stays readable in the error log.
- **M3 (built):** DocumentEngine (Pandoc) + VisionEngine (`scan+ocr.txt`, in-process).
- **UI/UX (2026-12-01):** menu bar symbol `arrow.triangle.2.circlepath`, app icon in
  `Assets/AppIcon.icns` (blue squircle, white arrows; `CFBundleIconFile=AppIcon`). Settings has
  the folder checkboxes and the "Keep original files" checkbox (`keepOriginals` default false).
- **Menu bar + Settings window (2026-12-01, round 4):** custom template glyph
  (`lucide:repeat`, `Assets/MenuBarIcon.png/@2x`) with the app icon derived from the same glyph;
  status item built on `NSStatusItem` so hovering shows "RenameConvert — watching …"; popover
  header shows the app icon. Settings is a three-tab window (Folders / Tools / About):
  *Tools* shows each engine's health (magick, ffmpeg, pandoc, tectonic) with a one-click
  **Download** that runs `brew install <tool>` in the background (`ToolInstaller`) and explains
  the Homebrew requirement when `brew` is missing; *About* holds version, icon and the safety
  note. Ticking folders, `keepOriginals` and tool state all live in `AppState`.
- **Menu bar debugging note:** on macOS 26 the hosting process (`MenuBarAgent`) parks app status
  items in the trailing area; `NSStatusItem.button.window.frame` can report a bogus x (e.g. 390)
  even when the item draws correctly, so never conclude "invisible" from that frame. Verify by
  screenshotting the menu bar with the app running and not running and diffing:
  `magick off.png on.png -compose difference -composite -threshold 8% -format "%@" info:`.
  A text title and a template image both render; keep the template image (18 pt).
- **Trash naming (2026-12-01):** originals land in the Trash as `<stem>-original.<real format>`,
  so restoring is unambiguous. `DocumentEngine.contentExtension` supplies the extension
  (ZIP containers resolve to docx/odt/epub; text formats are sniffed).
- **Vision cold start (measured 2026-12-01):** the *very first* OCR on a machine takes ~32 s
  (macOS compiles and caches the text model, system-wide); after that it is ~0.16 s per image,
  including in a freshly launched app. Not a hang. `AppState.workingNote` says so in the popover,
  and the popover shows a spinner plus a live elapsed timer (`workingFile` / `workingStartedAt`)
  for every conversion. Conversions run one at a time on a serial queue, so a long OCR or video
  also delays the next file — that is expected.
- Settings → Tools lists the five external tools (magick, ffmpeg, pandoc, tectonic, librsvg) **and** a "Built into macOS" section
  (PDFKit, macOS text engine, Apple Vision). Keep that separation: built-ins have no path,
  version or Download button, and Tectonic is described by its real remaining job
  (Markdown/plain text/picture-heavy PDF), not as "the PDF tool".
- **0.2.0 (2026-12-02):** Convert a File..., Reveal in Finder, Retry, Check My Folders
  (`--audit`), scanned-PDF OCR, `+1200px`/`+50%`, and the new formats SVG (librsvg), PSD,
  ICO, animated GIF and AIFF. Smoke suite 79 checks.
- Version shown in About, the popover footer and the diagnostic report is just
  `AppInfo.version` (from `CFBundleShortVersionString`); the old "Milestones 1–3" label was
  removed 2026-12-01 at the user's request (it looked stale beside the version number).

## Roadmap

**Nothing is parked.** Both items from 2026-12-05 shipped the same day:

1. **A `.mov` → `.mp4` rename is a real MP4.** Renames inside the ISO-BMFF video family
   (`mp4`/`mov`/`m4v`) run a lossless `-c copy` remux (`MediaEngine+Remux.swift`) and prove the new
   brand; streams the target cannot hold are refused in plain words.
2. **`+min` means "shrink relative to the source, never grow."** Pictures are unchanged, audio
   follows the documented ladder, video lands at half the source size — every result is verified
   in bytes, and a missed promise is a failure.

The two items agreed on 2026-12-03 shipped in **v0.9.0**:

1. **Lossless video/audio metadata removal** for `+privacy` — `MediaEngine+Privacy.swift`.
2. **`--privacy-check <file>`** QA hook + a hand-built PNG-payload ICO fixture (smoke section 24).

The QA pass that followed (v0.10.0) built the **pairing matrix** and fixed the eleven real bugs it
found — see "What the pairing matrix found" above.

Everything else agreed for 2026-12-02 shipped across v0.2.0–v0.10.0; the history is in
`CHANGELOG.md` and the progress log below. Out-of-scope items are listed above.

New work starts only when the user asks for it or reports a bug. Every fix follows the global
smoke-suite rules: reproduce it, add the failing check, fix, re-run.

## What the pairing matrix found (2026-12-03, v0.10.0)

The matrix (`Tests/matrix_test.sh`) converted **every source into every target** and checked the
bytes. It found eleven real bugs in one run. The lessons, so they are not repeated:

- **A format the app can *write* must also be a format it can *recognise*.** `FileSignature.accepts`
  did not know `rst`, `org` or `ipynb` were plain text, so the app converted them and then threw
  the result away ("the output is a TEXT file, not .rst"). **The writer and the sniffer must agree.**
- **`FileSignature.detect` must read the tail as well as the head.** Pandoc writes a notebook's
  `nbformat` at the *end*, so a notebook with a picture in it was detected as plain text. The
  `tail(_:)` helper exists for this.
- **ImageMagick's ICO writer refuses anything over 256 × 256.** Every route that writes an icon has
  to scale down first — `ImageEngine.convert` does it for pictures, `PDFEngine.pageImage` for a
  rendered page.
- **FFmpeg has no muxer for webp, heic or ico.** A frame for those three is taken as a PNG and
  **ImageMagick** writes it (`MediaEngine.stillFrame(…magick:)`). The planner must pass the
  `magick` path to the media engine.
- **VP9 needs a full-range pixel format.** The WebM branch has to pass `-pix_fmt yuv420p`, or a
  paletted GIF, an ICO or a 16-bit PSD is refused by the encoder.
- **`textutil` reads a file by its *name*.** A renamed `.doc` (`report.txt`) was read as plain text
  and came out as mojibake. `LegacyDocEngine.stage(_:)` copies the file under its real name first —
  the same trick `SpeechEngine.stageCopy` uses.
- **A legacy `.doc` must be routed before the general picture branch**, or the `.doc` is handed to
  ImageMagick directly and fails. The order in `ConversionPlanner` matters.
- **Pandoc cannot read LaTeX.** `DocumentEngine.isLaTeX(_:)` recognises a `.tex` file (whole
  document *or* fragment) so it is refused in plain words. `FileSignature.alreadyMatches` must
  **not** claim a LaTeX file already matches `.md`/`.txt` — that would quietly rename it as if it
  were Markdown.
- **An audio size limit was silently ignored.** `MediaEngine.audioBitrate(targetBytes:duration:)`
  (0.92 factor) works out the bitrate that fits, and the conversion retries three times with a
  lower bitrate; if even the lowest does not fit, the app says so. `audioRefusal` lets a size
  limit bypass the "cannot add quality" rule, and refuses it on a lossless target.
- **`--privacy-check` refused every sound and video.** It now cleans a copy the way `+privacy` does
  and looks again with `MediaEngine.leftoverTags(_:ffmpeg:)`.
- **A refusal message that lists formats must build the list from the real sets.**
  `ConversionRouter.pictureFormats` / `documentFormats` / `mediaFormats` / `audioFormats` do that,
  so the text cannot drift away from what the app supports.
- **A format the app can write must be in every list that mentions it.** `.markdown` was a
  Markdown target, but the OCR rule only named `.md` and `.txt`, so a photo renamed `.markdown`
  quietly became a document with the picture in it while `photo.md` asked for `+ocr`. The same
  applied to transcription: a recording renamed `.markdown` was refused as "not a document" while
  `.md` and `.txt` were transcribed. **One list, used by every rule that mentions it:**
  `DocumentEngine.plainTextTargets` is the single list of plain-text targets; `VisionEngine
  .textTargets` and `SpeechEngine.textTargets` *refer* to it rather than copying it, and the
  refusal, the modifier rule and the planner use it too. When a text format is added, that one
  list is the place. (`FileSignature.accepts` keeps its own, longer list — that one is about
  "which byte types may land in this target", not about which targets hold plain text.)
- **A failure row must say the reason, not the exit code.** `EngineRun.message` is what the row
  shows; `stderr` is only the error log. The OCR engine now sets `message` too, so "No readable
  text was found in <file>." appears in the row instead of "Apple Vision failed with exit code 1".
- **A doc table that claims a measurement must be generated by a script.** `Tests/
  make_conversion_tables.py` rebuilds the tables in `docs/CONVERSIONS.md` from the matrix's own
  `results.tsv`, so a tick is measured, not typed. Run it after every matrix run. It also refuses
  to invent a tick for a pair the matrix did not measure (it leaves the old cell and says how many
  it left alone).

## Progress log (newest first)

- **2026-12-12 — v0.12.19 — demo files to try** — `Scripts/make_demo_files.sh` generates a
  small friendly set (HEIC photo, OCR scan, short clip, song, Markdown note, spoken voice
  memo; Forge "Try" folder pattern, nothing downloaded), staged into the DMG as
  **Try RenameConvert** and verified inside the mounted image; README/website mention it.
  Also today, at the user's request: ten older GitHub DMG releases deleted (tags stay) and
  the publishing rules amended — keep the latest three releases on the page, and don't cut a
  DMG release for every small change. Suite 486 passed / 0 failed / 1 skipped (twice).
  **Next:** wait for the user's next bug or request.

- **2026-12-12 — v0.12.18 — Finder Sync items grouped in a submenu** — Finder flattens a bare
  menu returned by `menu(for:)`, so in 0.12.17 Convert…/Transcribe appeared as separate
  top-level context-menu entries (user screenshot). They now sit inside a
  `RenameConvert` submenu item (`item.submenu =`); the suite checks the appex binary
  references `setSubmenu:` so the flattening can't silently return. Suite 479 passed /
  0 failed / 1 skipped (twice). **Next:** wait for the user's next bug or request.

- **2026-12-10 — v0.12.17 — Finder Sync extension** — an `.appex` (compiled directly by
  `build_app.sh` with swiftc against FinderSync.framework, embedded in `Contents/PlugIns`,
  signed before the outer signature) badges items in watched folders and adds a RenameConvert
  submenu (**Convert… / Transcribe**) in Finder's right-click menu. It monitors
  the home folder plus watched folders, and hands selections to the main app over a
  `renameconvert://service?action=…&file=…` URL handled in `AppDelegate.application(_:open:)`
  (same chooser/transcribe paths as the Services entries). `--install` runs `pluginkit -a`
  and `pluginkit -e use`; users may also need to enable it in Settings → General → Login
  Items → Extensions. Registration here required all of: `_NSExtensionMain` entry,
  `NSExtensionAttributes`, `CFBundleSupportedPlatforms`, and sandbox + app-group
  entitlements (the suite checks each). Watched folders reach the sandboxed extension
  through the app-group container mirror in `FolderCatalog`.
  Suite 478 passed / 0 failed / 1 skipped. **Next:** wait for the user's next bug or request.

- **2026-12-10 — GitHub autoruns disabled (no code change)** — the scheduled pairing-matrix run
  (48886351368, on the 0.12.15 code) failed on the avif→ipynb crash already fixed in 0.12.16.
  At the user's instruction both workflows are now manual-dispatch only: `build.yml` lost its
  pull-request trigger and `matrix.yml` its Mon/Fri schedule. Local builds remain authoritative;
  pushing code triggers nothing.

- **2026-12-10 — v0.12.16 — text to speech (.txt → audio)** — a text file (or document) renamed to
  an audio extension is read aloud by `SpeechSynthesisEngine` (installed voices only; language
  from `+modifier`, else the text's script, else system; no voice → refusal by name). Synthesis
  runs through `/usr/bin/say` + FFmpeg encode — the AVSpeechSynthesizer write API starved in CLI
  processes without a pumped runloop (measured: 600 s timeout, no audio). The pairing matrix also
  caught a crash: `FileSignature.tail` underflowed UInt64 on files <256 KB during ipynb
  validation (avif → ipynb); fixed by construction and regression-checked with a picture-embedded
  notebook. Matrix rerun: **1548 pairs, 1056 converted, 492 refused, 0 failed**; tables regenerated.
  Suite 471 passed / 0 failed / 1 skipped. Also fixed in this cycle: `contentExtension` now sniffs
  plain-text formats (its own comment always said it did; `detected` is `"text"`, never nil, so
  originals were trashed as `-original.text` instead of e.g. `-original.md`). **Next:** Finder Sync extension (approved later item);
  otherwise wait for the next bug.

- **2026-12-10 — v0.12.15 — Convert service chooses the format in a panel** — one Services entry
  (no per-format entries): `FormatChooser.supportedOptions` trial-plans every candidate against
  the real planner for the file's bytes (current format excluded, `+ocr` variant tried for text
  targets), so the panel only offers reachable formats; a multi-file selection offers the
  intersection. Picking converts via `convertPicked` with that target (+ modifiers per file
  re-trialled). Transcribe stays the one-click text shortcut. Suite 464 passed / 0 failed /
  1 skipped (enumeration is behaviourally checked via `--formats` — picture offers PDF and
  never MP4, recording offers TXT and never JPG, document offers PDF and never MP4 — and the
  panel itself is GUI-verified by the user before publishing). Also fixed in this cycle:
  `destinationName` ignored a target-extension override when no modifiers were present, so
  chooser conversions wrote the new format's bytes into the old filename (PDF named `.jpg`);
  it now follows the typed extension whenever that differs from the name on disk — proven
  both ways via `--to pdf` (old rule: success row, PDF bytes in `.jpg`, no `.pdf` file).
  **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.6 GitHub release deleted (user instruction: no lies)** — the 0.12.6 release
  advertised Finder Services that did not yet appear in Finder (fixed across 0.12.7–0.12.10, with
  further Transcribe fixes in 0.12.12–0.12.14). The release was deleted at the user's request;
  the `v0.12.6` tag remains. Do not publish a release claiming a feature before it is verified
  working on this Mac.

- **2026-12-10 — v0.12.14 — staged-copy cleanup must never delete the source** — `stageCopy`
  returns the source URL itself when the filename already carries the media extension (the
  Finder-service path; watcher renames are always `.txt`-named so they always copy), and the
  recognition cleanup `defer` then permanently deleted the user's recording. The router failed
  at the Trash step ("nothing was changed" — false) and discarded the transcript. Cleanup now
  deletes only when a copy was actually made (`spoken != url`). The fake QA hook now runs
  after staging, and a behavioural suite check (`--transcribe` on a correctly-named source:
  transcript written *and* original survives in the Trash) was proven to fail with the guard
  removed and pass with it restored — the earlier grep tripwire stays as a second line.
  Suite 455 passed / 0 failed / 1 skipped. **Next:** Finder Sync extension (approved later item);
  otherwise wait for the next bug.

- **2026-12-10 — v0.12.13 — Transcribe service carries its .txt target** — 0.12.12's service passed
  `transcribe` as an extra modifier but the parsed target stayed `.mp3`, so every invocation was
  refused by ModifierRules before Speech was even asked ("+transcribe writes a text file").
  `ConversionRouter` gained `targetExtensionOverride` (threaded through `AppState.convertPicked`),
  and `FinderServiceProvider` dedupes identical requests within 10 s (this macOS has delivered
  service requests twice — two identical refusal records were the tell). Suite 451 passed /
  0 failed / 1 skipped. **Next:** Finder Sync extension (approved later item); otherwise wait
  for the next bug.

- **2026-12-10 — v0.12.12 — Transcribe service converted exactly once** — correction to 0.12.11's
  theory: the double run was not delegate+provider delivery (removing the delegate changed
  nothing). The Transcribe handler renamed the file on disk inside a watched folder, so the
  watcher converted the rename *and* the handler's `convertPicked` converted it again — second
  run failed on the destination the first had written. The handler now passes `transcribe` as
  an extra modifier through `convertPicked` with no on-disk rename. Also: one instance per
  bundle id (`applicationDidFinishLaunching` terminates a duplicate launch; CLI modes exit
  before AppDelegate and are unaffected). Suite 451 passed / 0 failed / 1 skipped.
  **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.11 — Finder Services delivered once, not twice** — with `servicesProvider`
  set, this macOS also called the delegate `application(_:userData:error:)` fallback, so every
  service request ran twice (second Transcribe errored: source already renamed). The delegate
  fallback is removed — provider‑only delivery — and the Transcribe handler now treats a missing
  source whose `+transcribe.txt` rename already exists as done. Suite 451 passed / 0 failed /
  1 skipped. **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.10 — Finder Services named + enablement documented** — after the 0.12.9
  declaration fix the entries appeared in Keyboard Shortcuts → Services → Files and Folders as
  bare “Convert”/“Transcribe”, unchecked (Finder hides disabled services). Titles now carry the
  app name (“Convert with RenameConvert”, “Transcribe with RenameConvert”) and the README tells
  users to tick both once. Suite 451 passed / 0 failed / 1 skipped.
  **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.9 — Finder Services: drop NSSendTypes** — with provider + `NSPortName` +
  `NSSendFileTypes` Finder *still* hid both entries (also absent from Keyboard Shortcuts →
  Services). Remaining diff vs Droppy (working on this Mac): our extra
  `NSSendTypes = (public.file-url)`. Working services omit it or use legacy pasteboard names
  (`NSURLPboardType`); the UTI string appears to veto Finder's file matching. Removed it
  (Droppy’s exact shape), handler gained a path‑string fallback. If Finder still hides them,
  the next suspect is the ad‑hoc signature itself (no codesigning identities on this Mac).
  Suite 450 passed / 0 failed / 1 skipped.
  **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.8 — Finder Services declaration completed (NSPortName + NSSendFileTypes)** —
  v0.12.7 set the live provider, yet Finder still hid both entries. Comparing `pbs -dump` and the
  plists of working services (Droppy/MediaInfo/Nextpad++) showed the missing pieces: every working
  entry declares `NSPortName` and file-type matching (`NSSendFileTypes`: `public.item` for Convert,
  audio/movie/video for Transcribe). Declared now; suite 450 passed / 0 failed / 1 skipped.
  **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.7 — Finder Services actually appear in Finder** — 0.12.6 declared the
  services and `pbs -dump` showed them registered, but Finder hid the menu entries until the app
  set a live `NSApp.servicesProvider` (`FinderServiceProvider` with `@objc` methods named by
  `NSMessage`; the delegate method remains as fallback). Suite 447 passed / 0 failed / 1 skipped.
  **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.6 — Finder Services + manual update check** — right-click a file in Finder →
  RenameConvert → Convert (same picked path) or Transcribe (renames the recording to
  `+transcribe.txt` first); About gained a manual Check for Updates button (GitHub latest-release
  API on press only, no background checks, no Sparkle). Suite 447 passed / 0 failed / 1 skipped.
  **Next:** Finder Sync extension (approved later item); otherwise wait for the next bug.

- **2026-12-10 — v0.12.5 — per-row Undo + Cancel for the running job** — every success record now
  carries its undo entry (persisted with the history), so any row offers Undo, not only Undo Last.
  The working row's Cancel button stops the running tool/recogniser via a per-job
  `CancellationToken` installed on the serial work thread (router checkpoints before the original
  is touched; folder batches stop between files). Suite 445 passed / 0 failed / 1 skipped.
  **Next:** Finder Services entry + manual update check in About; Finder Sync extension after those.

- **2026-12-10 — draft releases deleted (no code change)** — the 29 pre-v0.11.0 draft releases were
  deleted at the user's request after they found the owner view of the Releases page dominated by
  old drafts. Their DMG/zip attachments are gone; all 35 tags remain with downloadable source
  archives. The page now shows only the six published releases (v0.11.0, v0.12.0–v0.12.4), newest
  first, for owner and public alike.

- **2026-12-10 — v0.12.4 — per-file speech language modifier + multi-select/drag-drop** — `lecture+hindi.txt`
  (also `+hi-in`, `+en`, `+english`…) listens in that language for that file only, overriding the
  picker; uninstalled languages are refused by name with the installed list, and the modifier on a
  picture points at `+ocr`. Convert a File… accepts multiple files, and dropping files on the
  popover converts them (folders ignored). Suite 444 passed / 0 failed / 1 skipped.
  **Next:** per-row Undo and Cancel for the running job, then Finder Services + update check;
  Finder Sync extension after those.

- **2026-12-10 — v0.12.3 — UI batch: failure badge, persistent history, sound toggle** — the status
  item shows a red unread-failure count (set in `AppState.insert`, cleared when the popover opens;
  `StatusItemController.updateBadge`); history persists last 20 records as JSON in
  `~/Library/Application Support/RenameConvert/history.json` (`RENAMECONVERT_HISTORY_FILE` overrides
  for QA — suite checks two `--picked` runs accumulate across relaunches, which is also why
  `PickedCommand` waits for a record id it has not seen). “Copy Error Log” is demoted to a link
  (red only while a failure is listed), the Speech row description wraps to two lines, and
  Settings → Folders gained the playSounds toggle (absent key = on). Suite 439 passed / 0 failed /
  1 skipped. **Next:** per-file speech language modifier (`+hindi`), then multi-select/drag-drop.

- **2026-12-10 — v0.12.2 — speech language picker + LANGUAGES.md** — Settings →
  Tools → Apple Speech now has a “Transcription language” picker (Auto = system language, or any
  installed on-device locale; saved in the `speechLocale` defaults key). Previously every recording
  was listened to in the system locale only (`en-IN` here), so Hindi speech came out as English —
  the `launchctl setenv RENAMECONVERT_SPEECH_LOCALE` pin was the only workaround. `docs/LANGUAGES.md`
  records the measured lists (speech 8 on-device, Vision OCR 33 auto-detected incl. Hindi/Marathi)
  and the README links to it. Suite 436 passed / 0 failed / 1 skipped (the new
  pin check is headless; the picker choice itself is GUI-verified manually with a Hindi recording
  (Auto gave Roman fragments, Hindi gave Devanagari; screenshot showed the picker on Hindi (India)
  with the green Allowed dot). Released automatically per the standing instruction below.
  **Next:** wait for the user's next bug; re-grant Speech Recognition once for the 0.12.2 build.

- **2026-12-10 — v0.12.1 — speech timeout fix + tag email scrub** —
  a long recording renamed `.txt` failed with "Nothing was transcribed … within 30 seconds": the budget
  was measured from the requested `.txt` name, which `AVURLAsset` cannot open for MP3 bytes, so it fell
  back to the 30 s floor. `SpeechEngine.text(of:)` now measures `timeBudget` from the staged copy;
  revised partial snapshots are merged via common prefix/suffix (`revises`) instead of appended, and a
  timeout keeps what was heard with an "incomplete" note in the row. `--picked`'s deadline is 900 s.
  Verified end-to-end on the user's 18m50s MP3 through the watcher: 22 KB / 4,191-word transcript to the
  end of the file, opening phrase once, original in Trash as `.mp3`. Suite 435 passed / 0 failed / 1 skipped
  (real-speech group gated on a direct-binary grant; the new 160-loop long-recording check lives there).
  Separately, the 24 annotated tags (`v0.1.5`–`v0.12.0`) carried a personal Gmail **tagger** — commits were
  already all-noreply — and were recreated with the noreply tagger at the same commits/messages and
  force-pushed under the owner bypass; a fresh public clone shows zero Gmail taggers and all 31 releases
  intact. The repo was already public.
  **Next:** wait for the user's next bug; re-grant Speech Recognition once for the 0.12.1 build.

- **2026-12-09 — open source (no version change)** — the repository is **public** under the **MIT** licence
  (`LICENSE`), with `THIRD-PARTY-NOTICES.md` for the Lucide (ISC) / Feather (MIT) artwork and the
  list of Homebrew tools that are run but never shipped. Because a public repo must not
  redistribute unlicensed material, the Nikon `Tests/fixtures/gps.jpg` was replaced by
  `Tests/make_gps_fixture.py`, which writes the same EXIF/GPS JPEG by hand (ImageMagick's
  `-set exif:` does not persist those tags here). `build.yml` no longer runs on every commit: it
  runs for a `v*` tag, a pull request, or manual dispatch. Main and `v*` tags are protected by
  rulesets (no deletion, no force-push, PR + `build` check), with the owner account and admin role
  as bypass actors so solo work is not blocked; Actions keeps read-only `GITHUB_TOKEN` and needs
  approval for outside pull requests. Suite: 435 passed / 0 failed / 1 skipped.
  **Next:** wait for the user's next bug; the matrix still runs Mondays and Fridays.

- **2026-12-05 — remux + `+min` (v0.12.0)** — `.mov` → `.mp4` (and the rest of the ISO-BMFF
  family) is now a lossless `-c copy` remux that proves the new brand; ProRes/PCM is refused with a
  sentence. `+min` is now "shrink relative to the source, never grow": audio one rung down the
  ladder (96→80→64→48→32, stereo floor 48, mono 32, bytes verified, one retry, refusal at the
  floor), video at most half the source size through the two-pass loop, refused below 120 kbps;
  image unchanged; photo → PDF honours it, while `+min` into text or Word is refused by name. The
  size loop now reports a missed promise instead of a false success. Suite 435 passed / 0 failed /
  1 skipped (the known Speech check).
  **Next:** released as v0.12.0 (DMG + source); wait for the user's next bug.
  Release: https://github.com/param1903/RenameConvert/releases/tag/v0.12.0
- **2026-12-05 — docs (no code change)** — recorded two user requests after measuring today's
  behaviour: (1) a `.mov` renamed `.mp4` is **silently ignored** by the ISO-BMFF family rule (bytes
  unchanged, still `ftypqt`), so the user wants a real MP4 — parked with a **lossless `-c copy`
  remux** as the proposed fix (tested: `ftypisom`, same size, instant), not a re-encode; (2) a
  middle-ground `+min` for video — measured on ~1 MB clips, CRF 28 alone was −40 % on clean screen
  content but **bigger** (+4 %/+22 %/+68 %) on camera-noise clips, so the proposal is CRF 28 with a
  never-larger fallback to ~80 % of the source size; `+5mb`/`+720p` stay the explicit instructions.
  Verified image `+min` (quality 78 + strip, 0 EXIF left) and found audio `+min` writes 96 kbps even
  when the source is lower, so a 64 kbps file grows — the guard is needed there too.
  **Decision (user approved):** audio = documented bitrate ladder + channel-aware floor + measured
  bytes + refusal at the floor; video = "at most half the source size" through the two-pass loop,
  verified. No code changed (user's data-limit pause).
  **Next:** implement the remux fix first when work resumes, then `+min` (audio ladder + video
  half-size).
- **2026-12-04 — docs (no code change)** — reverted the `.opencode/` ignore line: it only existed
  for the now-removed `opencode-telemetry` plugin. The global-QA pointer to the `qa` skill stays.
  **Next:** wait for the user's next bug or feature request.
- **2026-12-04 — docs (no code change)** — the global-QA pointer in this file now names the new
  global `qa` skill (`~/.config/opencode/skills/qa/SKILL.md`), which holds the "App projects —
  smoke suite & QA discipline" contract that moved out of the global `AGENTS.md`. Also added
  `.opencode/` to `.gitignore`: the `opencode-telemetry` plugin writes its slash-command files
  there in every project it runs in.
  **Next:** wait for the user's next bug or feature request.

- **2026-12-04 — Actions history cleanup (v0.11.0, no code change)** — removed the 7 non-green
  workflow runs (3 recent failures, the older `Release 0.3.6` failure, 3 cancelled) and kept all
  17 successful runs, including `fd268ae` (412 passed / 0 failed / 1 skipped). Both workflows stay
  active. Commits, tags and the v0.11.0 release are untouched.
  **Next:** wait for the user's next bug or feature request.

- **2026-12-04 — CI fix** — the last three Actions runs failed on two speech-guard checks that
  hard-coded **"started by Terminal"**. CI runs the bundle binary from a bare shell, where
  `__CFBundleIdentifier` is absent, so the guard correctly says *"macOS did not start this copy"*.
  The app was right; the test assumed a Terminal. The suite now tests all three starters
  explicitly — `com.apple.Terminal`, unset, and the app's own identifier — instead of trusting
  the ambient environment, so the wording is checked on every machine. Suite 412 passed / 0
  failed / 1 skipped (the real transcript, which the CLI cannot exercise).
  **Next:** confirm the Actions run for this push is green.

- **2026-12-04 — QA (v0.11.0)** — the one skipped suite check was verified by hand on the installed
  build: Settings → Tools shows **"Allowed."**, and a real M4A named `rc-speech-final.txt` was
  transcribed through the app's own GUI path (`open -a … --args --picked`, so the app is the
  responsible process) to *"The quick brown Fox jumps over lazy dog"*. The QA log row read
  `M4A → TXT · 40 bytes · original in Trash as rc-speech-final-original.m4a`, and the staging copy
  is proven by the recognition succeeding on a `.txt` name. No code changed; the suite remains
  408 passed / 0 failed / 1 skipped (that check only skips from the CLI, whose TCC identity is
  Terminal).
  **Next:** wait for the user's next bug or feature request.

- **2026-12-04 — v0.11.0** — **the Speech Recognition permission can now be asked for from the app**:
  Settings → Tools has an **Apple Speech** row with an **"Allow speech…"** button that shows what
  macOS says *and* whether the on-device model for your language is installed, then asks in two
  dialogs (the app's own words, then macOS's one-time prompt; "Not now" backs out with nothing
  changed). Once macOS has answered, the button becomes "Open System Settings…". New
  `--settings <tab>` opens the Settings window on a tab (a wrong name is refused, not guessed).
  The crash that interrupted the QA of the first attempt was **not an app bug**: macOS attributes
  a permission prompt to the process that started the app, so a copy started from a terminal was
  attributed to Terminal — and macOS *kills* a process whose responsible app has no
  `NSSpeechRecognitionUsageDescription` (exit 134, `termination.namespace = "TCC"`). Proven with a
  probe bundle and a four-way launch matrix. The app now checks `__CFBundleIdentifier` against its
  own bundle identifier and refuses **before** asking, with a sentence saying what to do instead;
  the `RENAMECONVERT_SPEECH_PROMPT=1` QA switch can no longer crash it either. Suite 408 (one
  check skipped until Speech Recognition is granted to this build).
  **Next:** re-grant Speech Recognition on this new build (the ad-hoc signature changed) and
  re-run the real transcript check; otherwise wait for the user's next bug.

- **2026-12-03 — v0.10.1** — three more fixes, all found while **cross-checking the documentation
  against the pairing matrix** (the matrix says a pair converted; the docs said it should not, and
  the app was right to refuse): a photo renamed `.markdown` was **not** asked for `+ocr` (only
  `.md` and `.txt` were, so `.markdown` quietly became a document with the picture in it); a
  recording or a video's soundtrack renamed `.markdown` was **refused as "not a document"** while
  `.md` and `.txt` were transcribed; and an OCR run that found no words said **"Apple Vision failed
  with exit code 1"** in the row instead of "No readable text was found in <file>".
  `DocumentEngine.plainTextTargets` is now the one list of plain-text targets, referred to (not
  copied) by the OCR engine and the speech engine, and used by the refusal, the modifier rule and
  the planner. `EngineRun.message` (the row) is set by the OCR engine, not only `stderr` (the error
  log). New `Tests/make_conversion_tables.py` rebuilds the tables in `docs/CONVERSIONS.md` from
  the matrix's own results file, so every tick in them is measured rather than typed. Suite 379.
  **Next:** re-grant Speech Recognition on this new build (the ad-hoc signature changed) and
  re-run the real transcript check; otherwise wait for the user's next bug.

- **2026-12-03 — v0.10.0** — the **pairing matrix**: 1,548 pairs (43 real sources × 36 targets),
  every result checked against the bytes that came out, every refusal checked for plain language.
  It found **11 real bugs**, all fixed and all now covered by smoke section 25: the audio size cap
  was ignored, `.rst`/`.org`/`.ipynb` were thrown away, a renamed `.doc` came out as mojibake, a
  document could not become an icon, a GIF/ICO/PSD could not become a WebM, a video could not
  become HEIC/WebP/ICO, a LaTeX file was mangled or quietly renamed, a picture could not be
  refused as a sound file in plain words, `--privacy-check` refused every recording, and a
  notebook with a picture in it was not recognised. Docs overhauled against the code (README,
  `docs/CONVERSIONS.md`, CHANGELOG with version links, and the in-app CLI help, Formats tab and
  About tab); the conversion tables are generated from the matrix results, so every tick is
  measured. Suite 371 (one check skipped until Speech Recognition is granted).
  **Next:** re-grant Speech Recognition on this new build (the ad-hoc signature changed) and
  re-run the real transcript check; otherwise wait for the user's next bug.

- **2026-12-03 — v0.9.0** — `+privacy` now works on sound and video: the streams are copied
  bit-for-bit (`-map 0 -c copy`) and every tag is dropped (`-map_metadata -1`, `-fflags
  +bitexact`), with a fallback to a re-encode when the target cannot hold the streams; the row
  says which happened. New `--privacy-check <file>` hook (runs on a copy) and a hand-built
  PNG-payload ICO fixture, so the "smuggled payload" refusal is now tested. Suite 333.
  **Next:** re-grant Speech Recognition on this new build (the ad-hoc signature changed) and
  re-run the real transcript check; otherwise wait for the user's next bug.

- **2026-12-03 — v0.8.1** — BMP and ICO are accepted for `+privacy` (they cannot carry EXIF/XMP/
  IPTC at all, so the result is checked rather than rewritten); refusal messages name the real
  list. Suite 296. **Next:** the two parked items — lossless video/audio metadata removal, and the
  `--privacy-check` hook + PNG-payload ICO fixture — in one rebuild, then re-grant Speech
  Recognition. The user stopped here to save tokens; nothing is half-done.

- **2026-12-03 — v0.8.0** — `+privacy` reaches the remaining formats and the rest of the containers:
  WebP/AVIF/GIF cleaned through their wrappers (pixels byte-identical), PDF also loses copied
  personal keys, inline `/PieceInfo`, `/Thumb`, `/ID` and unreferenced XMP, and office files lose
  template paths, tracked-change authors and save-from comments. Cleaned PDFs are reopened with
  PDFKit, repacked packages with `unzip -t`. Settings → About now says "All installed", not a wrong
  count. Suite 291. **Next:** wait for the user's next bug.

- **2026-12-03 — v0.7.0** — two features. **Speech to text**: a recording or a video's sound renamed
  to `.txt`/`.md` is transcribed by Apple's Speech framework, forced on-device; the first use asks
  for permission once; a language whose model is missing is refused, never uploaded. **Document
  privacy**: `+privacy` now cleans PDF (`/Info`, XMP, and EXIF/IPTC in embedded JPEGs by flipping
  APP1/APP13 markers to COM), docx (`docProps/`, comment authors, `word/media/` pictures), odt
  (`meta.xml`, `settings.xml`, thumbnails, `Pictures/`), epub (`dc:creator`/`contributor`/`date`,
  leftovers, pictures), rtf (`{\info}` + revision table) and html (author/generator meta). A format
  that cannot be cleaned is refused by name. Suite 261 (one check skipped until Speech Recognition
  is granted). **Next:** run the suite with Speech permission granted (or
  `RENAMECONVERT_SPEECH_BIN=/Applications/RenameConvert.app/Contents/MacOS/RenameConvert`) to
  exercise the real transcript path.

- **2026-12-03 — v0.6.2** — `+privacy` is now a promise about the *result*: a photo becoming a
  PDF/Word/GIF/WebP/`heif` embeds its metadata and is refused before any work, and a PDF/Word page
  becoming a picture (or `+privacy` on a document) is refused as pictures-only. `heif` was removed
  from the scrub list because ImageIO cannot write a `public.heif` destination. Suite 222.
  **Next:** decide on transcription (see the Forge comparison note); no gallery/sharing.

- **2026-12-03 — v0.6.1** — four default shortcuts (`web-ready`, `share`, `email`, `podcast`),
  editable/deletable in Settings → Formats with **Restore defaults**; malformed lines are shown
  with a reason instead of silently skipped; `--presets [defaults]` for inspection. Suite 213.
  **Next:** wait for the user's next bug; no gallery or sharing.

- **2026-12-03 — v0.6.0** — local modifier shortcuts (`web-ready = +1200px+privacy`, edited in
  Settings → Formats, expanded before every rule); wrong-kind and unknown modifiers are now
  **refused with a suggestion** instead of silently ignored (`+1080p` on a photo, `+privacyy`,
  `+1200px` on video, `+mute` on a picture); Ghostscript is a Tools-tab row with Download; CI
  actions moved to v7 (Node 20 warning gone). Suite 201. **Next:** wait for the user's next bug;
  the preset gallery is explicitly out of scope.

- **2026-12-03 — v0.5.0** — folder conversion: a folder renamed `name+1200px` (or `+privacy`,
  `+min`, `+80`, `+50%`, `+2mb`) runs that modifier over every picture directly inside, then
  renames the folder back. New `FolderPlan`/`FolderJob`, watcher `onNewFolder`, `--folder` CLI;
  non-pictures and already-modified files skipped, 100-file cap, a watched root is never renamed.
  Suite 183 locally and on CI. CI now installs poppler so the font check really runs; a missing
  optional tool reports `skip` instead of vanishing (that is how 182 vs 183 was caught).
  **Next:** the presets proposal (a local library of named modifier sets), or the user's next bug.

- **2026-12-03 — v0.4.1** — DMG installer (`Scripts/make_dmg.sh`) that mounts, runs and
  signature-checks its own image; CI builds it every push; README install points at it. Suite 169.
  **Next:** folder-level conversion (item 8), then the presets proposal.

- **2026-12-03 — v0.4.0** — `+privacy`: GPS/camera/serials/dates/author/XMP-IPTC removed, exposure
  kept, losslessly on JPEG/TIFF/HEIC (PNG by chunk surgery; AVIF/WebP/GIF/video refused). Also
  fixed the red CI (Ghostscript, now installed by the workflow) and the OCR check that accepted an
  error message. Suite 165. **Next:** DMG installer (item 5), then folder-level conversion
  (item 8), then the presets proposal.

- **2026-12-03 — v0.3.6** — image size promises (`+300kb`), a free-space guard (`--space`), and
  CI. Two bugs found while building them: `URL.resourceValues` caches file size (the size loop
  kept reading the first attempt), and the smoke suite called a `check()` helper that was never
  defined, so two assertions silently never ran. Suite 147. **Next:** privacy modifier, DMG,
  folder-level conversion (the user's 4, 5, 8 from the Forge comparison).

- **2026-12-02 — docs** — removed the finished 2026-12-02 roadmap (all 11 items shipped in
  0.2.0–0.3.5) and the third-party menu bar app named in the README troubleshooting.
  **Next:** nothing planned; wait for a user-reported bug.

- **2026-12-02 — v0.3.5** — video heights scale down only; upscaling is refused with a message
  that points at the new `+force` override (for devices that require a bigger frame). Images
  clamp, audio refuses, video refuses-with-override — the three policies are now deliberate and
  documented in README, CONVERSIONS and the Formats tab. Suite 143. **Next:** nothing planned;
  wait for a user-reported bug.

- **2026-12-02 — v0.3.4** — modifier table harmonised: `+480p` (144–2160) and `+128kbps`
  (8–320) share the `+80` (1–100) shape, with one line saying they are examples. README,
  CONVERSIONS and the in-app Formats tab match. Docs/UI text only. **Next:** nothing planned;
  wait for a user-reported bug.

- **2026-12-02 — v0.3.3** — Office files are refused in plain language (Excel workbook /
  PowerPoint deck) instead of Pandoc errors or silent mislabels; the ZIP family now compares the
  real container, so EPUB renamed `.docx` converts. Video heights documented 144p–2160p and
  `+360p`/`+480p` covered by tests. Suite 141. **Next:** nothing planned; wait for a
  user-reported bug.

- **2026-12-02 — v0.3.2** — smoke suite 93 → 135 checks (WMV added once the `asf` muxer was
  found): edge cases, a full format matrix,
  packaging and timing; the suite now leaves zero Trash entries and the numbering is fixed.
  Two real bugs fell out of the matrix: text→HTML/RTF was silently skipped, and `.ogg` output
  was rejected although Ogg Opus is correct. **Next:** nothing planned. Suite is complete at
  135 checks; wait for a user-reported bug, reproduce it, add the check, fix, re-run.

- **2026-12-02 — v0.3.0** released. Batch 2: WMV/FLV/TS as video sources, OPUS both ways, legacy
  `.doc` via textutil, RST/Org/ipynb document targets and ipynb as a source, plus a Settings →
  Formats tab that explains formats and modifiers in the app. Smoke 93 checks.

- **2026-12-02 — v0.2.2** released. Audio modifiers: `+96kbps` (8-320) and `+min` (96 kbps) for
  MP3/M4A/AAC/OGG; upscaling is refused with a plain message; WAV/FLAC/AIFF explain that a
  bitrate does not apply. Smoke 83 checks.

- **2026-12-02 — v0.2.1** released. Feedback fix: a hand-picked conversion now opens the popover
  and the row says "name (converted)" when the name does not change — converting in place used to
  look like nothing had happened. librsvg is now a real Tools-tab row (path, version, Download) and
  `--picked <file>` exercises the button's code path from the terminal. Both paths (watcher and
  picker) were reproduced successfully inside a Desktop subfolder.

- **2026-12-02 — v0.2.0** released. All ten scheduled items plus PSD: Convert a File..., Reveal in
  Finder, Retry, Check My Folders (`--audit`), scanned-PDF OCR, `+1200px`/`+50%`, SVG (librsvg
  installed), PSD, ICO, animated GIF and AIFF. Smoke 79 checks, all green, installed and released.
  Regression caught and fixed during the work: the `[0]` coder prefix broke multi-page TIFF → PDF.
- **2026-12-02 — PSD verified** on a real file (`header6.psd`, 957x200, 9 layers). The earlier
  "PSD is broken" note was a bad test: multi-layer PSDs write one numbered file per layer.

Append one short entry at the end of every working session that changes the project: date,
version, what changed, what is next. This is what lets a fresh session pick up without
re-reading the whole history. Details belong in `CHANGELOG.md`; this is the index.

- **2026-12-01 — v0.1.6** released. A file that merely *arrives* in a watched folder with an
  extension the app cannot produce (`.json`, `.dmg`) no longer becomes a red failure; the router
  returns `.ignored` before choosing an engine. Smoke 63 checks. Found by the user's stray
  `FontCraft-...zip.mdm.json` on the Desktop.
- **2026-12-01 — v0.1.5** released. QA pass: unidentifiable bytes are no longer called "already
  matching" (they run and fail loudly), files shorter than 12 bytes are still text, 0-byte files
  get their own message, and the dead "video → picture" smoke check runs again. Added
  `CHANGELOG.md`, updated README. Smoke 61 checks.
- **2026-12-01 — v0.1.4** released. Settings → Tools shows the built-in macOS engines separately
  from the four downloadable tools.
- **2026-12-01 — roadmap** for 2026-12-02 agreed: six UI/UX items plus "Batch 1" (SVG, MP4↔GIF,
  ICO↔PNG, AIFF). `librsvg` approved. PSD is the open question for tomorrow.
- **Next session:** greet, then test the user's real `.psd` with `magick <file>.psd out.png`
  before promising PSD. Then item 1 from the roadmap, one at a time.

## Publishing

- Source lives in `~/code/RenameConvert` and is pushed to the **public** GitHub repo
  `param1903/RenameConvert` (`origin` = `https://github.com/param1903/RenameConvert.git`), released
  under the **MIT** licence (`LICENSE`; artwork notices in `THIRD-PARTY-NOTICES.md`).
  `gh` is logged in as `param1903`, so releases and repo work happen from the terminal.
- **The repo is protected the way the Advaita Granthaah repo is** (2026-12-09): two rulesets,
  *main protection* on `refs/heads/main` (no deletion, no non-fast-forward, pull request required
  with 0 approvals and the `build` status check) and *release tags protection* on `refs/tags/v*`
  (no deletion, no update). Both carry bypass actors — repository admin role and the `param1903`
  account — so solo maintenance is not blocked. Actions: default `GITHUB_TOKEN` permissions are
  **read**, and pull-request workflows from **all** outside collaborators need approval. Do not
  remove the bypass actors without deciding to work through pull requests. Both workflows were
  re-enabled on 2026-12-09 (they had been disabled by hand while minutes were scarce); a public
  repo's standard runners are free, so the trigger list above is what keeps runs down.
  Secret scanning and push protection are on (free for public repos). The 29 pre-v0.11.0 releases
  were converted to **drafts** on 2026-12-09, then **deleted outright on 2026-12-10** at the user's
  request (their DMG/zip attachments are gone; all 35 `v*` tags remain, so each old version's
  source archive is still downloadable from its tag). **The Releases page stays short**
  (user instruction 2026-12-12): keep at most the **latest three** GitHub releases and delete
  the rest (`gh release delete <tag>`, tags stay). On 2026-12-12 ten older DMG releases
  (v0.11.0–v0.12.16) were deleted at the user's request — "it looks very ugly" — leaving
  v0.12.17/v0.12.18 (plus v0.12.19 the same day).
- Released versions so far: **v0.1.0 through v0.1.6**; the current `VERSION` in `build_app.sh`
  is the one being worked on. Bump it before a release and tag `v<version>`.
- **Updating the installed app is part of every release and every fix install (standing user
  instruction, 2026-12-10): quit the old running copy first, install the new build to
  `/Applications`, relaunch it, and verify the running bundle reports the new version
  (`CFBundleShortVersionString` on `/Applications/RenameConvert.app` plus a fresh pid/start time)
  before telling the user the system copy is updated. Never leave a previous build running while
  reporting an update done — a stale install is the classic "still shows the old version" bug.
- **Patch versions are automatic — do not ask each time (standing user instruction,
  2026-12-10, amended 2026-12-12).** When a fix lands on `main` with the suite green, bump the
  patch version, update the changelog and progress log, install the new build locally, tag and
  push in the same session. **Publish a GitHub Release with a DMG only when the change is
  worth a download** (a feature or milestone, or several small fixes accumulated) — not for
  every small change; after publishing, delete older releases so the page keeps the latest
  three (see above). **Local builds are authoritative** (user instruction,
  2026-12-10): do not trigger GitHub test builds routinely — `build.yml` no longer runs on
  release tags (manual dispatch only — all autoruns disabled 2026-12-10 at user instruction),
  and pushing code to `main` is always fine because it triggers nothing. The pairing matrix is
  manual-dispatch only too (run it locally before planner/engine/format-list releases).
- **Annotated tags carry the noreply tagger.** Commits have always used
  `***@users.noreply.github.com`, but the `v0.1.5`–`v0.12.0` annotated tags were created under a
  personal Gmail git identity and exposed it in every tag object (found and scrubbed 2026-12-10 by
  recreating the tags at the same commits and force-pushing under the owner bypass; all 31 releases
  stayed attached by tag name). Before tagging a release, check `git config user.email` is the
  noreply address — a tagger identity is public forever in the tag object.
- **Every repo gets a README, always**, and every release gets a **CHANGELOG.md** entry
  (Keep a Changelog format) before tagging. Keep both accurate when features change:
  what the app does, install, supported conversions, safety rules, build and test commands,
  troubleshooting. Screenshots live in `docs/` and are referenced by relative path. The full
  conversion matrix belongs in `docs/CONVERSIONS.md`, linked from the README.
  (User instruction 2026-12-01.)
- Commit the source, `Tests/`, `build_app.sh`, `Package.swift`, `README.md`, `CHANGELOG.md`,
  `docs/` and `AGENTS.md`. Never commit `.build/`, `build/`, or anything that looks like a
  key/token (see `.gitignore`).
- Ship the app in GitHub **Releases**, not only as source: `./build_app.sh`, then
  `./Scripts/make_dmg.sh` (which builds **and verifies** `build/RenameConvert-<version>.dmg`), tag
  `v<version>`, then
  `gh release create v<version> build/RenameConvert-<version>.dmg --title "RenameConvert <version>" --notes-file <file>`.
  Release notes list what is new and the macOS / Apple Silicon requirement; say plainly that the
  build is ad-hoc signed and not notarised.
- **A release carries exactly three files** (the user's choice, 2026-12-04): the **`.dmg`** plus
  GitHub's own **"Source code (zip)"** and **"Source code (tar.gz)"**, which GitHub generates from
  the tag. **Do not upload a separate `.app` zip** — it would make a fourth file.

## Testing / QA workflow

- **The global app rules apply here.** Result-based assertions, no network, no destructive
  cleanup, a check for every fixed bug — see the global `qa` skill
  (`~/.config/opencode/skills/qa/SKILL.md` → "App projects — smoke suite & QA discipline").
  `Tests/smoke_test.sh` is that suite.

- `swift build` and `./build_app.sh` must finish with **zero warnings and zero errors**.
- **Never trust `--dry-run` alone.** It builds a plan, so it skips the router's ignore rule,
  destination checks, Trash naming and output verification. Every routing change needs a
  `--convert` test that inspects the produced bytes (`file -b`), because a rename the app
  ignores still looks successful from the outside — the name changed, the content did not.
  `Tests/smoke_test.sh` section 11 does exactly this; keep it green.
- Outputs are checked against the requested format (`BackupManager.validate(url:expecting:)`):
  a writer that reports success but emits the wrong container is treated as a failure.
- `Tests/smoke_test.sh` must stay green: parser cases, tool resolution, ImageMagick dry runs,
  FFmpeg (`+mute`, 5 MB and 200 kB caps, audio track really gone), Pandoc, Vision OCR, and a
  rich-document PDF whose fonts are checked with `pdffonts` (no `LMRoman`) when available.
- CLI helpers built into the app binary (needed by QA and by us):
  `--tools`, `--parse "<filename>"`, `--dry-run <file>` (converts to a temp file, never touches
  the original), `--convert <file>` (full pipeline, moves original to Trash), `--help`.
  `--settings <tab>` starts the app and opens the Settings window on `folders`, `formats`, `tools`
  or `about` — the shortest route to a tab when testing. **A tab name that does not exist is
  refused** (exit 2, with the list of real ones), never silently replaced by the first tab.
  `--render-pdf <document> <out.pdf>` is internal: the helper process that
  `RichTextPDFEngine.convert` starts, so printing never blocks the menu bar app.
- **Before calling a fix done, walk the user's exact path** (learned 2026-12-01 the hard way: a
  same-extension guard made the app ignore *every* conversion, and `--dry-run` still reported
  success because it skips the router):
  1. Reproduce the user's steps end to end — create the file, rename it in a watched folder, watch
     the installed app do it. Not just the CLI, and not just `--dry-run`.
  2. Try the awkward variants of that format: multi-page, CMYK, 16-bit, big-endian, tiled,
     JPEG-compressed, `+keep`, a name with spaces.
  3. Inspect the **bytes** that came out (`file -b`, `qpdf --show-npages`), never only the exit code.
  4. Add or extend a smoke check for the exact bug, then re-run the full suite.
  5. Confirm the installed build at `/Applications` is the new one (relaunch it).
  6. **Before asking the user to retest, check the sample file is in Downloads** under its
     initial name (`speech.mp3`, `hindi.mp3`, `svc-en.mp3`, `svc-pic.jpg` are kept there).
     If a prior test consumed or trashed it, restore it yourself from the Trash renamed to
     its initial name — never ask the user to recreate it. (User instruction 2026-12-10.)
- Start at login uses `SMAppService.mainApp` (`LaunchAtLogin.swift`), not a LaunchAgent: macOS
  owns the item and the user can disable it in System Settings → General → Login Items. It
  needs the app in `/Applications`; errors are shown under the toggle. QA: `--login status|on|off`.
- The user pastes error output back. Fix compiler errors yourself, never ask the user to debug.
- TCC note: watching Desktop/Documents/Downloads can trigger a macOS folder-access prompt.
  Tell the user to allow it (System Settings → Privacy & Security → Files and Folders), and that
  moving the built app to `/Applications` keeps permissions stable.
