import AppKit
import Foundation

extension AppState {
    // MARK: - Working note

    static func workingNote(for url: URL) -> String? {
        guard let parsed = ParsedFilename.parse(url.lastPathComponent) else { return nil }
        if parsed.has("ocr") {
            return "The very first text reading on a Mac can take ~30 s while macOS prepares its OCR model. Later ones are instant."
        }
        if MediaEngine.supported.contains(parsed.targetExtension) {
            return "Video and audio conversions take time in proportion to the file size."
        }
        if parsed.targetExtension == "pdf" { return "The first PDF conversion can take minutes while the PDF engine downloads its parts. Later ones are quick." }
        return nil
    }

    // MARK: - Clipboard & report

    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func copyErrorLog() { copy(diagnosticText()) }

    func diagnosticText() -> String {
        ConversionRecord.diagnosticReport(
            watchedFolder: watchedFolders.isEmpty ? "none selected" : watchedFolders.map(\.path).joined(separator: ", "),
            watcherState: watcherError.map { "error — \($0)" } ?? (isPaused ? "paused" : "active"),
            tools: tools, records: records)
    }
}
