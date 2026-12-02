import AppKit
import Foundation

extension AppState {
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
