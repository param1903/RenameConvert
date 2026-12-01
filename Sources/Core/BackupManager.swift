import Foundation

/// Moves originals to the macOS Trash and can put them back.
/// Nothing here ever deletes a user file permanently.
final class BackupManager: @unchecked Sendable {
    struct TrashEntry {
        let originalURL: URL
        let trashURL: URL
        let outputURL: URL
    }

    struct Validation {
        let ok: Bool
        let reason: String
    }

    private let fm = FileManager.default

    static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    static func humanSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    /// Verifies an output file exists and is a non-empty regular file.
    static func validate(url: URL) -> Validation {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return Validation(ok: false, reason: "the output file is missing")
        }
        guard !isDirectory.boolValue else {
            return Validation(ok: false, reason: "the output is a folder, not a file")
        }
        let size = fileSize(url)
        guard size > 0 else {
            return Validation(ok: false, reason: "the output file is empty (0 bytes)")
        }
        return Validation(ok: true, reason: humanSize(size))
    }

    /// Moves a file to the Trash and returns its new location there.
    @discardableResult
    func trash(_ url: URL) throws -> URL {
        var resultingURL: NSURL?
        try fm.trashItem(at: url, resultingItemURL: &resultingURL)
        if let resultingURL = resultingURL as URL? {
            return resultingURL
        }
        // Trash succeeded but the system did not report where it went.
        let fallback = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".Trash", isDirectory: true)
            .appendingPathComponent(url.lastPathComponent)
        return fallback
    }

    /// Undo: move the converted copy to the Trash, bring the original back in place.
    func restore(_ entry: TrashEntry) throws -> String {
        guard fm.fileExists(atPath: entry.trashURL.path) else {
            throw BackupError.missingFromTrash(entry.trashURL.lastPathComponent)
        }
        if fm.fileExists(atPath: entry.outputURL.path) {
            try fm.trashItem(at: entry.outputURL, resultingItemURL: nil)
        }
        if fm.fileExists(atPath: entry.originalURL.path) {
            throw BackupError.destinationBusy(entry.originalURL.lastPathComponent)
        }
        try fm.moveItem(at: entry.trashURL, to: entry.originalURL)
        return "Restored \(entry.originalURL.lastPathComponent). The converted copy is in the Trash."
    }
}

enum BackupError: LocalizedError {
    case missingFromTrash(String)
    case destinationBusy(String)

    var errorDescription: String? {
        switch self {
        case .missingFromTrash(let name):
            return "The original file (\(name)) is no longer in the Trash, so it cannot be restored."
        case .destinationBusy(let name):
            return "A file called \(name) already exists, so the original could not be put back."
        }
    }
}
