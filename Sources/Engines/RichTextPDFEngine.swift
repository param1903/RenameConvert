import AppKit

/// Typesets a word-processor document with macOS's own text engine instead of LaTeX.
///
/// Pandoc's PDF route runs through LaTeX, which replaces the document's fonts, sizes and
/// alignment with its own (a 60 pt centred Times title came out as 10 pt Latin Modern).
/// AppKit's reader keeps them. It does **not** keep pictures, footnotes, equations, text boxes
/// or headers, so documents containing those still go through pandoc: content must never vanish.
enum RichTextPDFEngine {
    static let displayName = "macOS text engine"

    /// Whether AppKit can print this document without losing anything important.
    static func canRender(source: URL, detected: String?) -> Bool {
        guard let type = documentType(source: source, detected: detected) else { return false }
        switch type {
        case .officeOpenXML, .openDocument:
            return isSimpleZipDocument(source)
        case .rtf:
            guard let text = textSample(source) else { return false }
            return !["\\pict", "\\footnote", "\\header", "\\footer", "\\object"]
                .contains { text.contains($0) }
        case .html:
            guard let text = textSample(source) else { return false }
            let lowered = text.lowercased()
            return !["<img", "<svg", "<object", "<iframe"].contains { lowered.contains($0) }
        default:
            return false
        }
    }

    /// Runs the printer in a separate process of this app, so a long document never blocks the UI.
    static func convert(source: URL, output: URL) throws -> EngineRun {
        var run = EngineRun()
        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let invocation = CommandInvocation(
            executable: executable.path,
            arguments: ["--render-pdf", source.path, output.path]
        )
        run.commands.append("AppKit: print \(source.lastPathComponent) with its own fonts and layout")
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        // AppKit's document reader logs harmless CFURL chatter on stderr; it is not a failure.
        run.stderr = run.stderr
            .split(separator: "\n")
            .filter { !$0.contains("CFURL") }
            .joined(separator: "\n")
        return run
    }

    /// The actual printing, inside the `--render-pdf` helper process (main thread).
    static func render(source: URL, output: URL) throws {
        guard let type = documentType(source: source, detected: FileSignature.detect(source)) else {
            throw RenderError.unsupported
        }
        var raw: NSDictionary?
        let attributed = try NSAttributedString(
            url: source,
            options: [.documentType: type],
            documentAttributes: &raw
        )
        guard attributed.length > 0 else { throw RenderError.empty }

        let attributes = (raw as? [NSAttributedString.DocumentAttributeKey: Any]) ?? [:]
        let paper = (attributes[.paperSize] as? NSSize) ?? NSSize(width: 595.2, height: 841.8)
        let left = (attributes[.leftMargin] as? CGFloat) ?? 72
        let right = (attributes[.rightMargin] as? CGFloat) ?? 72
        let top = (attributes[.topMargin] as? CGFloat) ?? 72
        let bottom = (attributes[.bottomMargin] as? CGFloat) ?? 72

        let info = NSPrintInfo()
        info.paperSize = paper
        info.leftMargin = left
        info.rightMargin = right
        info.topMargin = top
        info.bottomMargin = bottom
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = output

        let width = max(paper.width - left - right, 72)
        let height = max(paper.height - top - bottom, 72)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        textView.textStorage?.setAttributedString(attributed)
        textView.isRichText = true
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)

        let operation = NSPrintOperation(view: textView, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run() else { throw RenderError.failed }
    }

    /// Which AppKit reader can open this file, or nil when none can.
    static func documentType(source: URL, detected: String?) -> NSAttributedString.DocumentType? {
        if detected == "zip" {
            switch DocumentEngine.zipFormat(source) {
            case "docx": return .officeOpenXML
            case "odt": return .openDocument
            default: return nil
            }
        }
        switch DocumentEngine.readerFormat(source) {
        case "rtf": return .rtf
        case "html": return .html
        default: return nil
        }
    }

    /// A DOCX/ODT whose document body holds nothing AppKit would drop.
    private static func isSimpleZipDocument(_ source: URL) -> Bool {
        let part = DocumentEngine.zipFormat(source) == "odt" ? "content.xml" : "word/document.xml"
        guard let result = try? CommandRunner.run(
            CommandInvocation(executable: "/usr/bin/unzip", arguments: ["-p", source.path, part]),
            timeout: 30
        ) else { return false }
        let xml = result.stdout
        guard !xml.isEmpty else { return false }
        let markers = [
            "<w:drawing", "<w:pict", "<v:imagedata", "<w:object", "<w:txbxContent",
            "<w:footnoteReference", "<w:endnoteReference", "<w:commentReference",
            "<w:headerReference", "<w:footerReference", "<m:oMath", "<w:ins ", "<w:del ",
            "<draw:image", "<draw:frame", "<text:note", "<text:tracked-changes"
        ]
        return !markers.contains { xml.contains($0) }
    }

    /// Up to 16 MB of text, or nil when the file is too big to judge safely.
    private static func textSample(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize),
              size <= 16_000_000 else { return nil }
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }
}

enum RenderError: LocalizedError {
    case unsupported
    case empty
    case failed

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return "this document type cannot be printed by the macOS text engine"
        case .empty:
            return "the document contains no readable text"
        case .failed:
            return "the PDF could not be written"
        }
    }
}
