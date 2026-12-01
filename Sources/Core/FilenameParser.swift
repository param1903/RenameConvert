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

    /// Modifiers are instructions, not part of the finished filename.
    var destinationName: String {
        hasModifiers ? "\(stem).\(typedExtension)" : originalName
    }

    var modifierSummary: String {
        modifiers.isEmpty ? "none" : modifiers.joined(separator: ", ")
    }

    func has(_ flag: String) -> Bool { modifiers.contains(flag) }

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
        default: return ext.lowercased()
        }
    }
}

/// Reads the first bytes of a file to find what it really is.
/// Used to skip ordinary renames (`photo.jpg` → `holiday.jpg` needs no conversion).
enum FileSignature {
    /// Plain-language refusals for pairings no engine can handle, or nil when the pair is fine.
    static func refusal(detected: String?, target: String, stem: String, hasOCR: Bool) -> String? {
        guard let detected else { return nil }
        // A photo is a picture, not a text document.
        if ImageEngine.supported.contains(detected), DocumentEngine.supported.contains(target), target != "pdf" {
            if (target == "txt" || target == "md"), !hasOCR {
                return "To read text out of an image, rename it to \(stem)+ocr.\(target)"
            }
            if target != "txt", target != "md" {
                return "A photo cannot become a .\(target) file. Use .pdf for a one-page PDF."
            }
        }
        // Pictures, sound and video do not cross over.
        if ImageEngine.supported.contains(target), MediaEngine.supported.contains(detected) {
            let kind = MediaEngine.videoTargets.contains(detected) ? "video" : "sound"
            return "This is a \(kind) file, not a picture — it cannot become a .\(target)."
        }
        if ImageEngine.supported.contains(target), detected == "zip" {
            return "This is a document, not a picture — it cannot become a .\(target)."
        }
        // RenameConvert writes PDFs but cannot read one back as text.
        if detected == "pdf", target != "pdf", DocumentEngine.supported.contains(target) {
            return "A PDF cannot be turned into a .\(target) file. RenameConvert can make PDFs, not read them back."
        }
        return nil
    }

    static func detect(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64), data.count >= 12 else { return nil }
        let bytes = [UInt8](data)

        func ascii(_ start: Int, _ length: Int) -> String {
            let end = min(start + length, bytes.count)
            guard start < end else { return "" }
            return String(decoding: bytes[start..<end], as: UTF8.self)
        }

        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return "jpg" }
        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 { return "png" }
        if bytes[0] == 0x49, bytes[1] == 0x49, bytes[2] == 0x2A, bytes[3] == 0x00 { return "tiff" }
        if bytes[0] == 0x4D, bytes[1] == 0x4D, bytes[2] == 0x00, bytes[3] == 0x2A { return "tiff" }
        if ascii(0, 4) == "RIFF", ascii(8, 4) == "WEBP" { return "webp" }
        if ascii(0, 4) == "RIFF", ascii(8, 4) == "WAVE" { return "wav" }
        if ascii(0, 4) == "RIFF", ascii(8, 4) == "AVI " { return "avi" }
        if ascii(0, 4) == "fLaC" { return "flac" }
        if ascii(0, 4) == "OggS" { return "ogg" }
        if ascii(0, 3) == "ID3" { return "mp3" }
        if bytes[0] == 0x1A, bytes[1] == 0x45, bytes[2] == 0xDF, bytes[3] == 0xA3 {
            return ascii(0, 64).contains("webm") ? "webm" : "mkv"
        }
        if ascii(0, 2) == "BM" { return "bmp" }
        if bytes[0] == 0xFF, bytes[1] & 0xF6 == 0xF0 { return "aac" }
        if bytes[0] == 0xFF, bytes[1] & 0xE0 == 0xE0 { return "mp3" }
        if ascii(0, 3) == "GIF" { return "gif" }
        if ascii(0, 4) == "%PDF" { return "pdf" }
        if bytes[0] == 0x50, bytes[1] == 0x4B { return "zip" }

        if ascii(4, 4) == "ftyp" {
            switch ascii(8, 4) {
            case "heic", "heix", "hevc", "hevx", "heim", "heis", "mif1", "msf1":
                return "heic"
            case "avif", "avis":
                return "avif"
            case "qt  ":
                return "mov"
            case "M4A ", "M4B ":
                return "m4a"
            default:
                return "mp4"
            }
        }
        return nil
    }
}
