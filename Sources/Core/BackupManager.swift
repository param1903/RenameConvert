import Foundation

/// Moves originals to the macOS Trash and can put them back.
/// Nothing here ever deletes a user file permanently.
final class BackupManager: @unchecked Sendable {
    struct TrashEntry {
        /// Where the original now lives (renamed to `<stem>-original.<format>`).
        let originalURL: URL
        /// Where it went in the Trash, or nil when the user asked to keep originals.
        let trashURL: URL?
        let outputURL: URL
    }

    struct Validation {
        let ok: Bool
        let reason: String
    }

    private let fm = FileManager.default

    static func fileSize(_ url: URL) -> Int64 {
        // A real stat, not URL.resourceValues: those are cached per URL and a file that is
        // rewritten in place (the size loop) would keep reporting its first size.
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func humanSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    /// Verifies an output file exists and is a non-empty regular file.
    static func validate(url: URL, expecting target: String? = nil) -> Validation {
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
        // A writer can claim success and still emit the wrong container: check the bytes too.
        if let target, let actual = FileSignature.detect(url),
           !FileSignature.accepts(actual: actual, target: target) {
            return Validation(ok: false, reason: "the output is a \(actual.uppercased()) file, not .\(target)")
        }
        return Validation(ok: true, reason: humanSize(size))
    }

    /// Moves a file to the Trash and returns its new location there.
    ///
    /// `preferredName` renames the file first, so the Trash shows the name it had *before*
    /// the user's rename (e.g. `rc-1-original.jpg` rather than `rc-1+min.jpg`).
    @discardableResult
    func trash(_ url: URL, preferredName: String? = nil) throws -> URL {
        var toTrash = url
        if let preferredName, !preferredName.isEmpty {
            toTrash = try rename(url, to: preferredName)
        }
        var resultingURL: NSURL?
        try fm.trashItem(at: toTrash, resultingItemURL: &resultingURL)
        if let resultingURL = resultingURL as URL? {
            return resultingURL
        }
        // Trash succeeded but the system did not report where it went.
        let fallback = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".Trash", isDirectory: true)
            .appendingPathComponent(toTrash.lastPathComponent)
        return fallback
    }

    /// Renames a file inside its own folder, adding a number if the name is taken.
    @discardableResult
    func rename(_ url: URL, to name: String) throws -> URL {
        guard name != url.lastPathComponent else { return url }
        let target = uniqueURL(in: url.deletingLastPathComponent(), preferredName: name)
        try fm.moveItem(at: url, to: target)
        return target
    }

    /// Trash name for an original: `photo-original.heic`, so it never looks like the
    /// converted file that now carries the clean name.
    static func originalName(stem: String, extension ext: String) -> String {
        ext.isEmpty ? "\(stem)-original" : "\(stem)-original.\(ext)"
    }

    /// Name for an original that stays next to the converted file.
    ///
    /// The `-original` tag exists only to keep the two names apart. When the format really
    /// changes (`report.docx` → `report.pdf`) the names already differ, so the original keeps
    /// its clean name — `report.docx`, not `report-original.docx`. Same-format conversions
    /// (`photo.png` → `photo+min.png`) and a clean name already taken still get the tag.
    func keptOriginalName(for source: URL, stem: String, target: String, realFormat: String) -> String {
        let clean = realFormat.isEmpty ? stem : "\(stem).\(realFormat)"
        guard realFormat.lowercased() != target.lowercased() else {
            return Self.originalName(stem: stem, extension: realFormat)
        }
        let cleanURL = source.deletingLastPathComponent().appendingPathComponent(clean)
        if cleanURL.path == source.path || !fm.fileExists(atPath: cleanURL.path) { return clean }
        return Self.originalName(stem: stem, extension: realFormat)
    }

    /// `.Trash` itself is handled by the system; we only need a free name in the source folder.
    private func uniqueURL(in folder: URL, preferredName: String) -> URL {
        let first = folder.appendingPathComponent(preferredName)
        guard fm.fileExists(atPath: first.path) else { return first }
        let ext = first.pathExtension
        let stem = first.deletingPathExtension().lastPathComponent
        for index in 2 ... 999 {
            let name = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            let candidate = folder.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return first
    }

    /// Undo: move the converted copy to the Trash, bring the original back in place.
    /// When the original was kept, only the converted copy is removed.
    func restore(_ entry: TrashEntry) throws -> String {
        if let trashURL = entry.trashURL, !fm.fileExists(atPath: trashURL.path) {
            throw BackupError.missingFromTrash(trashURL.lastPathComponent)
        }
        if fm.fileExists(atPath: entry.outputURL.path) {
            try fm.trashItem(at: entry.outputURL, resultingItemURL: nil)
        }
        guard let trashURL = entry.trashURL else {
            return "Removed \(entry.outputURL.lastPathComponent). The original was kept as \(entry.originalURL.lastPathComponent)."
        }
        if fm.fileExists(atPath: entry.originalURL.path) {
            throw BackupError.destinationBusy(entry.originalURL.lastPathComponent)
        }
        try fm.moveItem(at: trashURL, to: entry.originalURL)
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
