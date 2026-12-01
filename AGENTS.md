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
Sources/App/      RenameConvertApp.swift (@main launcher + MenuBarExtra + CLI), AppState.swift
Sources/Core/     FolderWatcher.swift (+ OutputGuard), FilenameParser.swift (+ FileSignature),
                  ConversionRouter.swift, ConversionRecord.swift (+ AppInfo, ConversionOutcome,
                  diagnostic report), BackupManager.swift
Sources/Engines/  BinaryResolver.swift (+ CommandRunner), ImageEngine.swift, MediaEngine.swift,
                  DocumentEngine.swift, VisionEngine.swift
Sources/UI/       MenuBarPopoverView.swift, SettingsView.swift
Tests/            smoke_test.sh
```

Rules of thumb:
- New behaviour goes into the matching existing file. If a file would pass 200 lines, move the
  data/formatting helper next to its type instead of inventing new files. Do not restructure the
  tree without asking the user.
- No third-party Swift dependencies. External work happens via CLI tools.
- Engine split: `ImageEngine` (ImageMagick), `MediaEngine` (FFmpeg), `DocumentEngine` (Pandoc),
  `VisionEngine` (Apple Vision OCR, in-process, no binary).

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
5. **Loop protection:** `FolderWatcher` debounces 0.3 s, ignores hidden files, `OutputGuard`
   marks produced URLs (10 s TTL), and ordinary renames (target extension already matches the
   detected file signature and no `+modifier`) are ignored entirely.
6. Ignore browser/OS temp extensions: `.crdownload`, `.download`, `.part`, `.tmp`, `.DS_Store`,
   `.filepart`, `.partial`.

## Filename conventions

- `name.ext` → ordinary rename, no conversion.
- `name.<newExt>` → convert to `newExt` (e.g. `photo.heic` renamed `photo.jpg`).
- `name+modifier+modifier.ext` → convert **and** clean the name to `name.ext`.
  Modifiers are lowercase, `+` separated, before the extension.
- Milestone 1 image modifiers: `min` (strip metadata + aggressive compression) and a bare
  number `1–100` (quality, e.g. `photo+80.jpg`). Multi-page inputs use `[0]` (first frame).
- `-auto-orient` is always applied so EXIF-rotated photos come out upright.
- Media modifiers (M2): `mute` (drop the audio track), `5mb` / `500kb` / `1.5gb` (keep the file
  under that size — two-pass libx264, retried with a lower bitrate up to 3 times), `720p`
  (scale to that height, width follows). Audio targets always drop the video stream.
- OCR (M3): an image renamed to `name+ocr.txt` (or `.md`) is read with Apple Vision and the text
  is written out. Requires the `ocr` modifier; without it the app explains how to add it.
- Documents (M3): any doc target (`.md`, `.docx`, `.odt`, `.rtf`, `.html`, `.epub`, `.tex`,
  `.txt`) goes through pandoc. Because the file already carries the *new* extension, the reader
  format is sniffed from the bytes and passed with `-f`; never trust the extension.

## Milestones

- **M1 (built):** watcher, parser, backup, binary resolver, ImageEngine
  (JPG/PNG/WebP/HEIC/TIFF/GIF/BMP/AVIF), full menu bar + settings UI, smoke test.
- **M2 (built):** MediaEngine — FFmpeg video/audio, `+mute`, `+5mb`, `+720p`.
  FFmpeg runs with `-loglevel error -nostdin` so stderr stays readable in the error log.
- **M3 (built):** DocumentEngine (Pandoc) + VisionEngine (`scan+ocr.txt`, in-process).
- **Trash naming (2026-12-01):** originals land in the Trash as `<stem>-original.<real format>`,
  so restoring is unambiguous. `DocumentEngine.contentExtension` supplies the extension
  (ZIP containers resolve to docx/odt/epub; text formats are sniffed).
- **Vision cold start (measured 2026-12-01):** the *very first* OCR on a machine takes ~32 s
  (macOS compiles and caches the text model, system-wide); after that it is ~0.16 s per image,
  including in a freshly launched app. Not a hang. `AppState.workingNote` says so in the popover,
  and the popover shows a spinner plus a live elapsed timer (`workingFile` / `workingStartedAt`)
  for every conversion. Conversions run one at a time on a serial queue, so a long OCR or video
  also delays the next file — that is expected.
- Version string reported by the app: "Milestones 1–3" (`AppInfo.milestone`, in
  `ConversionRecord.swift` next to the diagnostic report).

## Publishing

- Source lives in this folder only (no remote yet). Standing instruction from the user: once the
  build passes their QA, push everything to a **new private** GitHub repo.
- `git` is available; SSH to `git@github.com` works for account `param1903`. `gh` may or may not
  be authenticated — check `gh auth status` before relying on it to create the repo.
- Commit the source, `Tests/`, `build_app.sh`, `Package.swift` and `AGENTS.md`. Never commit
  `.build/`, `build/`, or anything that looks like a key/token (see `.gitignore`).
- Suggested one-shot publish (only after the user says the build is good):

  ```bash
  cd ~/code/RenameConvert
  gh repo create RenameConvert --private --source=. --remote=origin --push
  ```

## Testing / QA workflow

- `swift build` and `./build_app.sh` must finish with **zero warnings and zero errors**.
- `Tests/smoke_test.sh` must stay green: parser cases, tool resolution, ImageMagick dry runs,
  FFmpeg (`+mute`, 5 MB and 200 kB caps, audio track really gone), Pandoc, and Vision OCR.
- CLI helpers built into the app binary (needed by QA and by us):
  `--tools`, `--parse "<filename>"`, `--dry-run <file>` (converts to a temp file, never touches
  the original), `--convert <file>` (full pipeline, moves original to Trash), `--help`.
- The user pastes error output back. Fix compiler errors yourself, never ask the user to debug.
- TCC note: watching Desktop/Documents/Downloads can trigger a macOS folder-access prompt.
  Tell the user to allow it (System Settings → Privacy & Security → Files and Folders), and that
  moving the built app to `/Applications` keeps permissions stable.
