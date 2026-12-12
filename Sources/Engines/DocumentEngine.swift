import Foundation
import PDFKit

/// Document conversion through Pandoc.
///
/// The renamed file carries the *destination* extension, so the real source format is read
/// from the bytes and passed to pandoc explicitly with `-f` (never guessed from the name).
struct DocumentEngine {
    static let displayName = "Pandoc"
    static let supported: Set<String> = [
        "md", "markdown", "docx", "odt", "rtf", "html", "epub", "tex", "txt", "pdf",
        "rst", "org", "ipynb"
    ]

    /// The formats that hold plain text and nothing else. `.markdown` is the same format as
    /// `.md` — one list, so the rules that mention them cannot drift apart.
    static let plainTextTargets: Set<String> = ["txt", "md", "markdown"]

    /// Pandoc writes PDF through a LaTeX engine; any one of these will do.
    static let pdfEngines = ["tectonic", "xelatex", "lualatex", "pdflatex", "wkhtmltopdf"]

    static func pdfEngine() -> String? {
        for name in pdfEngines {
            for folder in BinaryResolver.searchPaths {
                let path = folder + "/" + name
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }

    static func convert(source: URL, target: String, modifiers: [String], output: URL, pandoc: String) throws -> EngineRun {
        var arguments: [String] = []
        if let reader = readerFormat(source) { arguments += ["-f", reader] }
        if target == "pdf" {
            guard let engine = pdfEngine() else {
                var run = EngineRun()
                run.exitCode = 1
                run.stderr = """
                PDF output needs a LaTeX engine, and none is installed.
                Install one with: brew install tectonic
                """
                return run
            }
            arguments += ["--pdf-engine", engine]
        } else if let writer = writerFormat(target) {
            arguments += ["-t", writer]
        }
        if ["html", "tex", "rtf", "epub"].contains(target) { arguments.append("--standalone") }
        arguments += [source.path, "-o", output.path]

        let invocation = CommandInvocation(executable: pandoc, arguments: arguments)
        var run = EngineRun()
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

    static func writerFormat(_ target: String) -> String? {
        switch target {
        case "md", "markdown": return "markdown"
        case "docx": return "docx"
        case "odt": return "odt"
        case "rtf": return "rtf"
        case "html": return "html5"
        case "epub": return "epub3"
        case "tex": return "latex"
        case "txt": return "plain"
        case "rst": return "rst"
        case "org": return "org"
        case "ipynb": return "ipynb"
        default: return nil
        }
    }

    /// Best-effort content sniffing for formats pandoc cannot identify from the new name.
    static func readerFormat(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 8192)) ?? Data()
        guard !head.isEmpty else { return nil }

        if head.starts(with: [0x50, 0x4B]) { return zipFormat(url) }

        let text = String(decoding: head, as: UTF8.self)
        if text.hasPrefix("%PDF") { return nil }
        if text.hasPrefix("{\\rtf") || text.hasPrefix("{\\pard") { return "rtf" }
        let lowered = text.lowercased()
        if lowered.contains("<!doctype html") || lowered.contains("<html") { return "html" }
        if isLaTeX(text) { return "latex" }
        if text.contains("\"nbformat\"") && text.contains("\"cells\"") { return "ipynb" }
        return "markdown"
    }

    /// Whether these bytes are LaTeX — a whole document or a fragment.
    ///
    /// Pandoc has no LaTeX reader, so a `.tex` file can only be *written* by this app, never
    /// read. Recognising one lets the app say so plainly instead of handing the bytes to
    /// Pandoc and reporting "exit code 43".
    static func isLaTeX(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 8192)) ?? Data()
        return isLaTeX(String(decoding: head, as: UTF8.self))
    }

    /// The same test on text that is already in hand.
    static func isLaTeX(_ text: String) -> Bool {
        if text.contains("\\documentclass") || text.contains("\\begin{document}") { return true }
        // A LaTeX fragment (what Pandoc writes without `--standalone`) starts with a
        // LaTeX command on its first meaningful line.
        let commands = ["documentclass", "usepackage", "begin", "section", "subsection",
                        "subsubsection", "chapter", "title", "author", "date", "maketitle",
                        "textbf", "emph", "textit", "item", "paragraph", "newpage",
                        "input", "include"]
        for rawLine in text.split(separator: "\n", maxSplits: 40) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            guard line.hasPrefix("\\") else { return false }
            let name = line.dropFirst().prefix(while: { $0.isLetter })
            return commands.contains(String(name))
        }
        return false
    }

    /// The extension the file really has, used to name the trashed original.
    /// `detected` is nil for plain-text formats (no magic bytes), so those are sniffed;
    /// a ZIP container is resolved to docx/odt/epub.
    static func contentExtension(_ url: URL, detected: String?) -> String {
        // `detected` is "text" for every plain-text format, so those fall through to the
        // sniff below — otherwise originals were trashed as `name-original.text`.
        if let detected, detected != "text" {
            return detected == "zip" ? (zipFormat(url) ?? "zip") : detected
        }
        switch readerFormat(url) {
        case "html": return "html"
        case "latex": return "tex"
        case "rtf": return "rtf"
        case "markdown": return "md"
        default: return url.pathExtension.lowercased()
        }
    }

    /// Which container a ZIP-based document really is (`docx`, `odt`, `epub`).
    static func zipFormat(_ url: URL) -> String? {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize > 0, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let sample: Data
        if fileSize <= 4_000_000 {
            sample = (try? handle.read(upToCount: fileSize)) ?? Data()
        } else {
            try? handle.seek(toOffset: UInt64(fileSize - 262_144))
            sample = (try? handle.read(upToCount: 262_144)) ?? Data()
        }
        let text = String(decoding: sample, as: UTF8.self)
        if text.contains("word/document.xml") { return "docx" }
        if text.contains("application/vnd.oasis.opendocument.text") { return "odt" }
        if text.contains("application/epub+zip") { return "epub" }
        // Office files this app cannot read: named so the refusal can be specific.
        if text.contains("xl/workbook.xml") || text.contains("xl/sharedStrings.xml") { return "xlsx" }
        if text.contains("ppt/presentation.xml") { return "pptx" }
        return nil
    }

    /// A photo wrapped in a document: pandoc embeds the picture (docx, odt, rtf, html, epub, tex).
    /// The image is copied to a temp file with its *real* extension first, because the renamed
    /// original carries the document extension.
    static func embedImage(source: URL, target: String, format: String, output: URL, pandoc: String) throws -> EngineRun {
        var run = EngineRun()
        let folder = FileManager.default.temporaryDirectory
        let copy = folder.appendingPathComponent("rc-photo-\(UUID().uuidString).\(format)")
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: source, to: copy)
        let markdown = folder.appendingPathComponent("rc-photo-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: markdown) }
        let link = "![](<\(copy.path)>)"
        try link.write(to: markdown, atomically: true, encoding: .utf8)
        var arguments = ["-f", "markdown"]
        if let writer = writerFormat(target) { arguments += ["-t", writer] }
        if ["html", "tex", "rtf", "epub"].contains(target) { arguments.append("--standalone") }
        arguments += [markdown.path, "-o", output.path]
        let invocation = CommandInvocation(executable: pandoc, arguments: arguments)
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

}
