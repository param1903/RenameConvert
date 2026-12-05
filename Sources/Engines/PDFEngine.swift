import Foundation
import PDFKit

/// Everything that goes through a PDF: reading one back as text, or typesetting a document and
/// rendering its single page as a picture.
struct PDFEngine {
    static let displayName = "PDFKit"

        /// Text of every page, read in-process with PDFKit (no extra tool).
    static func pdfText(_ url: URL) -> String {
        guard let document = PDFDocument(url: url) else { return "" }
        return (0 ..< document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n\n")
    }

    /// A PDF becomes text directly, or any other document through pandoc.
    /// When the PDF has no text layer (a scan), its pages are rendered and read with Vision.
    static func fromPDF(source: URL, target: String, output: URL, pandoc: String, magick: String?) throws -> EngineRun {
        var run = EngineRun()
        run.commands.append("PDFKit: read the text of \(source.lastPathComponent)")
        var text = pdfText(source)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let magick {
            text = try ocrText(source: source, magick: magick, run: &run)
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            run.exitCode = 1
            run.stderr = "This PDF has no text layer, and no readable text was found in its pages."
            return run
        }
        if DocumentEngine.plainTextTargets.contains(target) {
            try text.write(to: output, atomically: true, encoding: .utf8)
            return run
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("rc-pdf-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: temp) }
        try text.write(to: temp, atomically: true, encoding: .utf8)
        var arguments = ["-f", "markdown"]
        if let writer = DocumentEngine.writerFormat(target) { arguments += ["-t", writer] }
        if ["html", "tex", "rtf", "epub"].contains(target) { arguments.append("--standalone") }
        arguments += [temp.path, "-o", output.path]
        let invocation = CommandInvocation(executable: pandoc, arguments: arguments)
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

    /// OCR every page of a picture-only PDF. Returns "" when nothing readable was found.
    private static func ocrText(source: URL, magick: String, run: inout EngineRun) throws -> String {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-ocr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pages = PDFDocument(url: source)?.pageCount ?? 0
        var texts: [String] = []
        for index in 0 ..< pages {
            let page = folder.appendingPathComponent(String(format: "page-%04d.png", index))
            let render = CommandInvocation(executable: magick, arguments: [
                "-density", "200", "\(source.path)[\(index)]",
                "-background", "white", "-flatten", page.path
            ])
            run.commands.append(render.shellCommand)
            let rendered = try CommandRunner.run(render)
            run.absorb(rendered)
            guard rendered.exitCode == 0 else { return "" }
            if let text = try? VisionEngine.recognise(page) { texts.append(text) }
        }
        return texts.joined(separator: "\n\n")
    }

    /// A text or document file as a single picture: typeset to PDF, insist it fits one page,
    /// then let ImageMagick render that page.
    static func pageImage(source: URL, target: String, output: URL, pandoc: String, magick: String,
                          useRich: Bool) throws -> EngineRun {
        var run = EngineRun()
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("rc-page-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: pdf) }

        if useRich {
            // Same fonts and layout as the document, then just render the page.
            let rich = try RichTextPDFEngine.convert(source: source, output: pdf)
            run.commands += rich.commands
            if !rich.stderr.isEmpty { run.stderr += rich.stderr }
            if !rich.succeeded { run.exitCode = rich.exitCode; run.timedOut = rich.timedOut }
        } else {
            guard let engine = DocumentEngine.pdfEngine() else {
                run.exitCode = 1
                run.stderr = "Turning text into a picture needs a typesetting engine. Install one with: brew install tectonic"
                return run
            }
            var arguments: [String] = []
            if let reader = DocumentEngine.readerFormat(source) { arguments += ["-f", reader] }
            arguments += ["--pdf-engine", engine, source.path, "-o", pdf.path]
            let layout = CommandInvocation(executable: pandoc, arguments: arguments)
            run.commands.append(layout.shellCommand)
            run.absorb(try CommandRunner.run(layout))
        }
        guard run.exitCode == 0 else { return run }

        let pages = PDFDocument(url: pdf)?.pageCount ?? 1
        guard pages <= 1 else {
            run.exitCode = 1
            run.stderr = "This text needs \(pages) pages, and a picture holds one. Save it as .pdf instead, or shorten it."
            return run
        }

        var renderArgs = ["-density", "150", "\(pdf.path)[0]", "-background", "white", "-flatten"]
        if target == "ico" {
            // ImageMagick's ICO writer refuses anything larger than 256 px.
            renderArgs += ["-resize", "256x256>"]
        }
        renderArgs.append("\(ImageEngine.formatToken(for: target)):\(output.path)")
        let render = CommandInvocation(executable: magick, arguments: renderArgs)
        run.commands.append(render.shellCommand)
        run.absorb(try CommandRunner.run(render))
        return run
    }

    /// A picture (or a multi-page TIFF, or an animated GIF) as one PDF, keeping every page.
    ///
    /// ImageMagick writes a separate one-page PDF per frame; PDFKit then assembles them in order.
    /// This is deliberate: ImageMagick's PDF writer on macOS only ever emits the first frame.
    static func pagesToPDF(source: URL, target: String, output: URL, magick: String,
                           sourceFormat: String? = nil, modifiers: [String] = []) throws -> EngineRun {
        var run = EngineRun()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-pages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pattern = folder.appendingPathComponent("page-%04d.pdf").path
        // Every frame matters here (a multi-page TIFF), so no [0] selector.
        let input = ImageEngine.inputArgument(source: source, detected: sourceFormat, firstFrame: false)
        var args = [input, "-auto-orient"]
        if sourceFormat == "psd" { args.append("-flatten") }
        // `+min` on a photo becoming a PDF is a size instruction too: lower the JPEG quality
        // inside the page and strip its metadata, rather than accepting the modifier and
        // quietly ignoring it.
        if let quality = ImageEngine.quality(target: "pdf", modifiers: modifiers) {
            args += ["-quality", String(quality)]
        }
        if modifiers.contains("min") { args.append("-strip") }
        args.append(pattern)
        let render = CommandInvocation(executable: magick, arguments: args)
        run.commands.append(render.shellCommand)
        run.absorb(try CommandRunner.run(render))
        guard run.exitCode == 0 else { return run }

        let parts = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !parts.isEmpty else {
            run.exitCode = 1
            run.stderr = "No pages could be read from \(source.lastPathComponent)."
            return run
        }

        let document = PDFDocument()
        for part in parts {
            guard let partDocument = PDFDocument(url: part) else { continue }
            for index in 0 ..< partDocument.pageCount {
                if let page = partDocument.page(at: index)?.copy() as? PDFPage {
                    document.insert(page, at: document.pageCount)
                }
            }
        }
        guard document.pageCount > 0, document.write(to: output) else {
            run.exitCode = 1
            run.stderr = "The pages could not be assembled into a PDF."
            return run
        }
        return run
    }
}
