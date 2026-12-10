import Foundation

/// Build metadata shown in the UI and in the diagnostic report.
enum AppInfo {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0-dev"
    }
    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
}

extension Notification.Name {
    /// Posted after a hand-picked file finishes, so the menu bar popover can show the result.
    static let renameConvertShowPopover = Notification.Name("RenameConvertShowPopover")
}

enum ConversionStatus: String, Codable {
    case success
    case failed
}

/// One conversion row. Codable so AppState can persist the history across relaunches.
struct ConversionRecord: Identifiable, Codable {
    let id: UUID
    let date: Date
    let sourceName: String
    let destinationName: String
    let sourcePath: String
    let destinationPath: String
    let engine: String
    let status: ConversionStatus
    let message: String
    let command: String?
    let exitCode: Int32?
    let stderr: String?
    let bytes: Int64
    /// Where the original lives now (its kept name, or its pre-rename path when trashed),
    /// where it sits in the Trash (nil when it was kept), and the converted file's path.
    /// Optional so history written before per-row undo still decodes.
    let undoOriginalPath: String?
    let undoTrashPath: String?
    let undoOutputPath: String?

    var isSuccess: Bool { status == .success }

    /// This row's undo entry, when the conversion produced one — the per-row Undo button.
    var trashEntry: BackupManager.TrashEntry? {
        guard let undoOriginalPath, let undoOutputPath else { return nil }
        return BackupManager.TrashEntry(
            originalURL: URL(fileURLWithPath: undoOriginalPath),
            trashURL: undoTrashPath.map { URL(fileURLWithPath: $0) },
            outputURL: URL(fileURLWithPath: undoOutputPath)
        )
    }

    var tooltip: String {
        var lines = ["\(sourcePath) → \(destinationPath)", "Engine: \(engine)", "Result: \(message)"]
        if let command { lines.append("Command: \(command)") }
        lines.append("Exit code: \(exitCode.map(String.init) ?? "not started")")
        if let stderr, !stderr.isEmpty { lines.append("stderr: \(stderr.trimmingCharacters(in: .whitespacesAndNewlines))") }
        return lines.joined(separator: "\n")
    }

    func diagnosticLines() -> [String] {
        var lines = [
            "[\(status.rawValue.uppercased())] \(sourceName) → \(destinationName)",
            "time: \(date.formatted(date: .abbreviated, time: .standard))",
            "engine: \(engine)",
            "source: \(sourcePath)",
            "destination: \(destinationPath)",
            "result: \(message)"
        ]
        if let command { lines.append("command: \(command)") }
        lines.append("exit code: \(exitCode.map(String.init) ?? "not started")")
        if let stderr, !stderr.isEmpty {
            let indented = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: "\n      ")
            lines.append("stderr: \(indented)")
        }
        return lines
    }

    static func make(
        source: URL,
        destination: URL?,
        engine: String,
        status: ConversionStatus,
        message: String,
        command: String? = nil,
        exitCode: Int32? = nil,
        stderr: String? = nil,
        bytes: Int64 = 0,
        undo: BackupManager.TrashEntry? = nil
    ) -> ConversionRecord {
        ConversionRecord(
            id: UUID(),
            date: Date(),
            sourceName: source.lastPathComponent,
            destinationName: destination?.lastPathComponent ?? source.lastPathComponent,
            sourcePath: source.path,
            destinationPath: destination?.path ?? source.path,
            engine: engine,
            status: status,
            message: message,
            command: command,
            exitCode: exitCode,
            stderr: stderr,
            bytes: bytes,
            undoOriginalPath: undo?.originalURL.path,
            undoTrashPath: undo?.trashURL?.path,
            undoOutputPath: undo?.outputURL.path
        )
    }
}

extension ConversionRecord {
    /// The full text behind the "Copy Error Log" button.
    static func diagnosticReport(
        watchedFolder: String,
        watcherState: String,
        tools: [ToolInfo],
        records: [ConversionRecord]
    ) -> String {
        var lines = [
            "RenameConvert diagnostic report",
            "Generated: \(Date().formatted(date: .abbreviated, time: .standard))",
            "Version: \(AppInfo.version) · \(AppInfo.architecture)",
            "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Watched folder: \(watchedFolder)",
            "Watcher: \(watcherState)",
            "",
            "Tools on this Mac:"
        ]
        tools.forEach { lines.append($0.diagnosticLine) }
        lines.append("")
        lines.append("PATH searched: \(BinaryResolver.searchPaths.joined(separator: ":"))")
        lines.append("")
        if records.isEmpty {
            lines.append("No conversions recorded since launch.")
        } else {
            lines.append("Conversions (newest first):")
            for (index, record) in records.enumerated() {
                lines.append("")
                lines.append("\(index + 1). \(record.diagnosticLines().joined(separator: "\n   "))")
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct ConversionOutcome {
    let record: ConversionRecord?
    let undo: BackupManager.TrashEntry?

    static let ignored = ConversionOutcome(record: nil, undo: nil)
}
