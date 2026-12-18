import SwiftUI

/// Settings → Formats: what can be converted, and every modifier, in the app itself.
struct FormatsView: View {
    @StateObject private var presets = PresetEditor()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                Divider()
                pictures
                Divider()
                documents
                Divider()
                media
                Divider()
                modifiers
                Divider()
                shortcuts
                Divider()
                limits
            }
            .padding(20)
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rename to Convert").font(.headline)
            Text("There is nothing to launch and nothing to choose. Rename a file in a watched folder so its extension says what you want, and the conversion happens. The original goes to the Trash — undo puts it back.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 3) {
                example("photo.heic", "photo.jpg", "becomes a JPEG")
                example("scan.png", "scan+ocr.txt", "reads the text in the picture")
                example("song.mp3", "song+96kbps.mp3", "re-encodes at 96 kbps")
                example("report.docx", "report.pdf", "keeps the document's fonts")
            }
            .font(.caption.monospaced())
        }
    }

    private func example(_ from: String, _ to: String, _ note: String) -> some View {
        HStack(spacing: 6) {
            Text(from).foregroundStyle(.secondary)
            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
            Text(to).fontWeight(.medium)
            Text("— \(note)").foregroundStyle(.secondary)
        }
    }

    private var pictures: some View {
        section("Pictures", rows: [
            ("jpg, png, webp, heic, tiff, gif, bmp, avif, ico", "any picture format, or a PDF"),
            ("svg logo or icon", "png, jpg, webp, heic, tiff, gif, bmp, avif, ico, PDF"),
            ("psd (Photoshop)", "any picture format, or a PDF (layers flattened)"),
            ("video", "any picture format (the first frame)"),
            ("any PDF", "any picture format — choose pages (first, every, or specific) and resolution (300 dpi by default)")
        ])
    }

    private var documents: some View {
        section("Documents", rows: [
            ("docx, odt, rtf, html, epub, md, markdown, txt, rst, org, ipynb", "any of those, or a PDF"),
            ("pdf with text", "txt, md, docx, odt, rtf, html, epub, tex, rst, org, ipynb, a picture (choose pages and resolution)"),
            ("pdf that is a scan", "the same — read with Apple Vision for text; pictures choose pages and resolution"),
            ("doc (old Word)", "docx, odt, rtf, html, epub, txt, md, rst, org, ipynb, PDF"),
            ("a photo", "docx, odt, rtf, html, epub, tex, rst, org, ipynb, PDF"),
            ("text or a document", "any picture format — choose pages (first, every, or specific) and resolution (300 dpi by default)"),
            ("tex (LaTeX)", "a .tex file can be written, never read — Pandoc cannot read LaTeX")
        ])
    }

    private var media: some View {
        section("Video and audio", rows: [
            ("mp4, mov, m4v, mkv, webm, avi", "video, audio, a still frame, animated gif"),
            ("wmv, flv, ts, m2ts", "read only — the app never writes them"),
            ("animated gif", "mp4 and the other video formats"),
            ("mp3, m4a, aac, wav, flac, ogg, opus, aiff", "any of those"),
            ("a recording, or a video's sound", "txt, md, markdown — speech to text, on this Mac"),
            ("a picture", "a video — one frame. It cannot become a sound file."),
            ("a document", "it cannot become a video or a recording")
        ])
    }

    private func section(_ title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 8) {
                    Text(row.0).font(.caption.monospaced())
                        .frame(width: 250, alignment: .leading)
                    Image(systemName: "arrow.right").font(.caption2)
                        .foregroundStyle(.tertiary).padding(.top, 2)
                    Text(row.1).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var modifiers: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Modifiers").font(.headline)
            Text("Add after a + in the filename, before the extension. The converted file gets the clean name.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(ModifierHelp.all, id: \.name) { item in
                HStack(alignment: .top, spacing: 8) {
                    Text(item.name).font(.caption.monospaced())
                        .frame(width: 140, alignment: .leading)
                    Text(item.effect).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Combine them: holiday+min+1200px.jpg")
                .font(.caption2).foregroundStyle(.tertiary)
            Text("On a folder name the picture modifiers apply to every picture inside: holiday+1200px.")
                .font(.caption2).foregroundStyle(.tertiary)
            Text("Re-encoding at a higher bitrate than the original is refused: it cannot add quality.")
                .font(.caption2).foregroundStyle(.tertiary)
            Text("Speech to text happens on this Mac with Apple Speech. You can allow it up front in Settings → Tools (Apple Speech); until then, the first recording asks for permission once. A language whose model is missing is refused, never sent to Apple.")
                .font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your shortcuts").font(.headline)
            Text("One per line: a name, =, then the modifiers. Type the name after a + in a filename — photo+share.jpg is the same as photo+1200px+privacy.jpg. Works on folder names too. Stored on this Mac only.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $presets.text)
                .font(.caption.monospaced())
                .frame(minHeight: 104, maxHeight: 150)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            ForEach(PresetStore.problems(presets.text).prefix(3), id: \.line) { issue in
                Text("Line \(issue.line) will be skipped: \(issue.reason).")
                    .font(.caption2).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text(presets.text.isEmpty
                     ? "No shortcuts yet. Add a line above."
                     : "In use: +" + PresetStore.names(presets.text).joined(separator: ", +"))
                    .font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Restore defaults") { presets.restoreDefaults() }
                    .controlSize(.small)
                    .help("Put back web-ready, share, email and podcast")
            }
        }
    }

    private var limits: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Not supported").font(.headline)
            Text("Camera RAW (DNG, CR2, NEF), Apple Pages/Keynote/Numbers, Excel and PowerPoint files (XLSX, PPTX), archives (ZIP, RAR, 7z), fonts and 3D models. Each needs a different engine, and renaming is the wrong gesture for them. A plain CSV is text, so it converts like any other text file; only a real spreadsheet container is refused.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Privacy is a promise about the result. +privacy is refused when the result could still carry the details — a format with no place to remove them — and the row says why instead of claiming the file is clean. On a recording or a video it removes every tag and keeps the sound and the picture exactly as they were.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Safety: a conversion is written to a hidden temporary file first, checked, and only then swapped in. An existing file is never overwritten. Originals are moved to the Trash, never deleted.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Saves as you type; @StateObject because the command-line toolchain has no @State macro.
private final class PresetEditor: ObservableObject {
    private var isRestoring = false

    @Published var text: String {
        didSet { if !isRestoring { PresetStore.save(text) } }
    }

    init() { text = PresetStore.text() }

    func restoreDefaults() {
        isRestoring = true
        text = PresetStore.defaultText
        isRestoring = false
        PresetStore.reset()   // absent means "show the built-ins", so updates reach it too
    }
}

/// One row of the modifier table.
private struct ModifierHelp {
    let name: String
    let effect: String

    static let all: [ModifierHelp] = [
        ModifierHelp(name: "+min", effect: "pictures: strip metadata and compress hard (quality 78)\naudio: one step down a bitrate ladder (96 → 80 → 64 → 48 → 32), never larger\nvideo: at most half the file size, never larger\nnot for WAV, FLAC or AIFF — they say so"),
        ModifierHelp(name: "+80 (1–100)", effect: "JPEG / WebP quality"),
        ModifierHelp(name: "+1200px", effect: "fit the longest side, never enlarging"),
        ModifierHelp(name: "+50%", effect: "scale both sides by 50%"),
        ModifierHelp(name: "+2mb", effect: "keep the file under that size (kb, mb, gb)\na picture loses quality then pixels; a recording gets a lower bitrate; a film is re-encoded to fit"),
        ModifierHelp(name: "+privacy", effect: "pictures: remove GPS, camera and author details, keep exposure\ndocuments: remove author, company and software fields (PDF, DOCX, ODT, EPUB, RTF, HTML)\nsound and video: remove every tag, keeping the streams untouched"),
        ModifierHelp(name: "+ocr", effect: "read the text in a picture into .txt, .md or .markdown"),
        ModifierHelp(name: "+transcribe", effect: "turn a recording or a video's sound into .txt, .md or .markdown (not needed: name.txt alone works)"),
        ModifierHelp(name: "+hindi, +english, +hi-in…", effect: "listen in that language when a recording becomes text — only languages with an installed model (Settings → Tools lists them); overrides the picker for this file"),
        ModifierHelp(name: "+mute", effect: "drop the sound track from a video"),
        ModifierHelp(name: "+480p (144–2160)", effect: "scale the video down to that height"),
        ModifierHelp(name: "+force", effect: "with a video height, allow scaling up (adds no detail)"),
        ModifierHelp(name: "+128kbps (8–320)", effect: "lossy audio bitrate (+128k is the short form)"),
        ModifierHelp(name: "+keep", effect: "leave the original next to the converted file")
    ]
}
