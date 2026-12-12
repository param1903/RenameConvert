import AppKit
import SwiftUI

/// The panel behind the Finder "Convert with RenameConvert" service: pick the output
/// format for this file. Options are the formats the planner confirms it can actually
/// produce from these bytes — never a fixed list that might offer a dead end.
@MainActor
final class FormatChooser: NSObject, NSWindowDelegate {
    struct Option {
        let ext: String
        let label: String
        let modifiers: [String]
    }

    private var panel: NSWindow?
    private var completion: ((Option?) -> Void)?

    /// Show the chooser for one file (or several, when a selection was converted together).
    func choose(fileName: String, fileCount: Int, options: [Option], completion: @escaping (Option?) -> Void) {
        finish(nil)
        self.completion = completion

        let view = FormatChooserView(
            fileName: fileName,
            fileCount: fileCount,
            options: options,
            onPick: { [weak self] option in self?.finish(option) },
            onCancel: { [weak self] in self?.finish(nil) }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Convert with RenameConvert"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 540, height: 560))
        window.center()
        panel = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish(_ option: Option?) {
        guard let completion else { return }
        self.completion = nil
        panel?.close()
        panel = nil
        completion(option)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        finish(nil)
        return true
    }

    // MARK: - Which formats can this file become?

    /// The formats worth offering for one file, in a sensible order. Each candidate is
    /// trial-planned against the real planner (no conversion is run), so the list cannot
    /// drift from what the engines support for these bytes. The file's own format is
    /// excluded — converting to the same format is the rename workflow's job.
    ///
    /// The planner alone is not the filter: its media branch accepts any source FFmpeg
    /// can open, so a still picture can be trial-planned into a video. The documented
    /// supported pairs (docs/CONVERSIONS.md) are narrower, so candidates are first
    /// restricted to the formats documented for this kind of file, then planner-confirmed.
    static func supportedOptions(for url: URL) -> [Option] {
        let detected = FileSignature.detect(url)
        let realFormat = DocumentEngine.contentExtension(url, detected: detected)
        let planner = ConversionPlanner(resolver: BinaryResolver())
        let stem = ParsedFilename.parse(url.lastPathComponent)?.stem
            ?? url.deletingPathExtension().lastPathComponent
        guard let allowed = allowedFormats(for: detected) else { return [] }

        var seen = Set<String>()
        var options: [Option] = []
        for candidate in orderedCandidates() {
            let canonical = ParsedFilename.canonical(candidate)
            guard seen.insert(canonical).inserted else { continue }
            if canonical == detected || candidate == realFormat { continue }
            // Same exclusion the router applies to a plain rename (e.g. Markdown offered
            // back to itself): converting would be a no-op, so do not offer it.
            if FileSignature.alreadyMatches(source: url, detected: detected, target: candidate,
                                            extensionMatches: url.pathExtension.lowercased() == candidate) { continue }
            guard allowed.contains(candidate) || allowed.contains(canonical) else { continue }
            guard let modifiers = workingModifiers(planner: planner, url: url, stem: stem,
                                                   candidate: candidate, canonical: canonical,
                                                   detected: detected) else { continue }
            options.append(Option(ext: candidate,
                                  label: label(for: candidate, detected: detected),
                                  modifiers: modifiers))
        }
        return options.sorted {
            (priorityRank($0.ext), $0.ext) < (priorityRank($1.ext), $1.ext)
        }
    }

    /// The modifiers a choice needs for this file (`+ocr` for a picture becoming text),
    /// or nil when the planner cannot make this pair at all.
    static func modifiers(for url: URL, ext: String) -> [String]? {
        let detected = FileSignature.detect(url)
        let stem = ParsedFilename.parse(url.lastPathComponent)?.stem
            ?? url.deletingPathExtension().lastPathComponent
        return workingModifiers(planner: ConversionPlanner(resolver: BinaryResolver()),
                                url: url, stem: stem, candidate: ext,
                                canonical: ParsedFilename.canonical(ext), detected: detected)
    }

    private static func workingModifiers(planner: ConversionPlanner, url: URL, stem: String,
                                         candidate: String, canonical: String, detected: String?) -> [String]? {
        let probe = url.deletingLastPathComponent()
            .appendingPathComponent(".renameconvert-probe.\(candidate)")
        for modifiers in [[String](), ["ocr"]] {
            if !modifiers.isEmpty, !VisionEngine.textTargets.contains(candidate) { continue }
            let parsed = ParsedFilename(
                originalName: "\(stem).\(candidate)", stem: stem, modifiers: modifiers,
                typedExtension: candidate, targetExtension: canonical)
            let plan = planner.makePlan(source: url, parsed: parsed, output: probe, detected: detected)
            if plan.run != nil { return modifiers }
        }
        return nil
    }

    private static let priority = [
        "jpg", "png", "webp", "heic", "tiff", "gif", "bmp", "avif", "ico", "pdf",
        "mp4", "mov", "m4v", "webm", "mkv", "avi", "mp3", "m4a", "aac", "flac", "ogg",
        "opus", "wav", "aiff", "docx", "odt", "epub", "rtf", "html", "md", "txt",
        "tex", "rst", "org", "ipynb"
    ]

    /// Every writable format exactly once, in priority order — so `jpg` (not `jpeg`),
    /// `tiff` (not `tif`) and `html` (not `htm`) are the spellings on offer.
    private static func orderedCandidates() -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        let universe = ConversionRouter.allFormats
        for preferred in priority {
            if let match = universe.first(where: { ParsedFilename.canonical($0) == preferred }) {
                if seen.insert(ParsedFilename.canonical(match)).inserted { result.append(match) }
            }
        }
        for candidate in universe.sorted() where seen.insert(ParsedFilename.canonical(candidate)).inserted {
            result.append(candidate)
        }
        return result
    }

    /// Formats documented for this kind of source (docs/CONVERSIONS.md): pictures become
    /// pictures or PDF (plus OCR text), videos give frames/audio/text, recordings become
    /// sound files or text, documents become documents or pictures. Anything else is
    /// never offered, however permissive a single engine might be.
    private static func allowedFormats(for detected: String?) -> Set<String>? {
        guard let detected else { return nil }
        if ImageEngine.readable.contains(detected) {
            return ImageEngine.supported.union(["pdf"]).union(VisionEngine.textTargets)
        }
        if MediaEngine.videoTargets.contains(detected) || MediaEngine.readableVideo.contains(detected) {
            return MediaEngine.videoTargets.union(ImageEngine.supported).union(VisionEngine.textTargets)
        }
        if MediaEngine.audioTargets.contains(detected) || detected == "opus" {
            return MediaEngine.audioTargets.union(VisionEngine.textTargets)
        }
        return DocumentEngine.supported.union(ImageEngine.supported).union(MediaEngine.audioTargets)
    }

    private static func priorityRank(_ ext: String) -> Int {
        priority.firstIndex(of: ext) ?? priority.count
    }

    private static func label(for ext: String, detected: String?) -> String {
        if ext == "txt", let detected, MediaEngine.readable.contains(detected) {
            return "Plain text — transcribe"
        }
        let fromVideo = detected.map {
            MediaEngine.videoTargets.contains($0) || MediaEngine.readableVideo.contains($0)
        } == true
        if ext == "txt" {
            return "Plain text"
        }
        let known: [String: String] = [
            "jpg": "JPEG image", "png": "PNG image", "webp": "WebP image", "heic": "HEIC image",
            "tiff": "TIFF image", "gif": fromVideo ? "Animated GIF" : "GIF image",
            "bmp": "BMP image", "avif": "AVIF image", "ico": "Windows icon", "pdf": "PDF document",
            "mp4": "MP4 video", "mov": "QuickTime movie", "m4v": "M4V video", "webm": "WebM video",
            "mkv": "Matroska video", "avi": "AVI video", "mp3": "MP3 audio", "m4a": "AAC audio (M4A)",
            "aac": "AAC audio", "flac": "FLAC audio", "ogg": "Opus audio (Ogg)", "opus": "Opus audio",
            "wav": "WAV audio", "aiff": "AIFF audio", "docx": "Word document", "odt": "OpenDocument text",
            "epub": "EPUB ebook", "rtf": "Rich text", "html": "HTML page", "md": "Markdown",
            "tex": "LaTeX", "rst": "reStructuredText", "org": "Org mode", "ipynb": "Jupyter notebook"
        ]
        return known[ext] ?? "\(ext.uppercased()) file"
    }
}

/// The chooser's content: the file's name up top, every reachable format as a tile,
/// number-key shortcuts for the first nine, Esc to cancel.
struct FormatChooserView: View {
    let fileName: String
    let fileCount: Int
    let options: [FormatChooser.Option]
    let onPick: (FormatChooser.Option) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "doc.badge.arrow.up")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(fileCount > 1
                         ? "Choose the output format for all \(fileCount) files."
                         : "Choose the output format.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(Array(options.enumerated()), id: \.element.ext) { index, option in
                        Button { onPick(option) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.ext.uppercased())
                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                Text(option.label)
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if index < 9 {
                                    Text("⌘\(index + 1)")
                                        .font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    }
                }
            }

            HStack {
                Spacer()
                Text("⌘1–9 quick choose · Esc cancels")
                    .font(.caption2).foregroundStyle(.tertiary)
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
        }
        .padding(16)
        .frame(width: 540, height: 560)
        .onExitCommand { onCancel() }
    }
}
