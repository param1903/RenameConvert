import Foundation

/// A filename split into conversion instructions, e.g. `clip+mute+5mb.mp4`.
struct ParsedFilename {
    /// The name exactly as it exists on disk.
    let originalName: String
    /// Name without modifiers and without the extension.
    let stem: String
    let modifiers: [String]
    /// Extension exactly as the user typed it (lowercased).
    let typedExtension: String
    /// Extension normalised for comparisons (`jpeg` → `jpg`, `tif` → `tiff`, `heif` → `heic`).
    let targetExtension: String

    var hasModifiers: Bool { !modifiers.isEmpty }

    /// Modifiers are instructions, not part of the finished filename. The typed
    /// extension also wins whenever it differs from the name on disk — that is the
    /// case when a caller overrides the target (the Finder Convert chooser): without
    /// it, a no-modifier override conversion wrote the new format's bytes into the
    /// old filename (a PDF named `.jpg`, found 2026-12-10).
    var destinationName: String {
        let onDiskExtension = (originalName as NSString).pathExtension.lowercased()
        return (hasModifiers || typedExtension != onDiskExtension) ? "\(stem).\(typedExtension)" : originalName
    }

    var modifierSummary: String {
        modifiers.isEmpty ? "none" : modifiers.joined(separator: ", ")
    }

    func has(_ flag: String) -> Bool { modifiers.contains(flag) }

    /// The same file with extra instructions appended (a folder's modifiers).
    func adding(_ extra: [String]) -> ParsedFilename {
        let merged = modifiers + extra.filter { !modifiers.contains($0) }
        return ParsedFilename(
            originalName: originalName,
            stem: stem,
            modifiers: merged,
            typedExtension: typedExtension,
            targetExtension: targetExtension
        )
    }

    /// Parses a single filename. Returns nil for names that are not convertible files.
    static func parse(_ filename: String) -> ParsedFilename? {
        guard !filename.isEmpty, !filename.hasPrefix(".") else { return nil }
        guard let dotIndex = filename.lastIndex(of: ".") else { return nil }

        let extensionStart = filename.index(after: dotIndex)
        guard extensionStart < filename.endIndex else { return nil }
        let typedExtension = String(filename[extensionStart...]).lowercased()
        guard typedExtension.count <= 10,
              typedExtension.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }

        let base = String(filename[..<dotIndex])
        guard !base.isEmpty else { return nil }

        var pieces = base.components(separatedBy: "+")
        let stem = pieces.removeFirst()
        guard !stem.isEmpty else { return nil }

        let modifiers = pieces
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }

        return ParsedFilename(
            originalName: filename,
            stem: stem,
            modifiers: modifiers,
            typedExtension: typedExtension,
            targetExtension: canonical(typedExtension)
        )
    }

    static func canonical(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpeg", "jpe", "jfif": return "jpg"
        case "tif": return "tiff"
        case "heif": return "heic"
        case "aif", "aifc": return "aiff"
        default: return ext.lowercased()
        }
    }
}
