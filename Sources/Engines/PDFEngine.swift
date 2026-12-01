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
    static func fromPDF(source: URL, target: String, output: URL, pandoc: String) throws -> EngineRun {
        var run = EngineRun()
        run.commands.append("PDFKit: read the text of \(source.lastPathComponent)")
        let text = pdfText(source)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            run.exitCode = 1
            run.stderr = "This PDF has no text in it — most likely scanned pages (pictures of text)."
            return run
        }
        if ["txt", "md", "markdown"].contains(target) {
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

    /// A text or document file as a single picture: typeset to PDF, insist it fits one page,
    /// then let ImageMagick render that page.
    static func pageImage(source: URL, target: String, output: URL, pandoc: String, magick: String) throws -> EngineRun {
        var run = EngineRun()
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("rc-page-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: pdf) }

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
        guard run.exitCode == 0 else { return run }

        let pages = PDFDocument(url: pdf)?.pageCount ?? 1
        guard pages <= 1 else {
            run.exitCode = 1
            run.stderr = "This text needs \(pages) pages, and a picture holds one. Save it as .pdf instead, or shorten it."
            return run
        }

        let render = CommandInvocation(executable: magick, arguments: [
            "-density", "150", "\(pdf.path)[0]", "-background", "white", "-flatten",
            "\(ImageEngine.formatToken(for: target)):\(output.path)"
        ])
        run.commands.append(render.shellCommand)
        run.absorb(try CommandRunner.run(render))
        return run
    }
}
