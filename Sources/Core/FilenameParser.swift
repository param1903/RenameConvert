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
        case "aif", "aifc": return "aiff"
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
        // Text out of a photo needs the OCR modifier; everything else wraps the picture.
        if detected == "svg", (target == "txt" || target == "md") {
            return "An SVG drawing has no text layer to read. Convert it to .png or .pdf instead."
        }
        if ImageEngine.readable.contains(detected), (target == "txt" || target == "md"), !hasOCR {
            return "To read text out of an image, rename it to \(stem)+ocr.\(target)"
        }
        // Sound has no picture to give; video gives a frame instead.
        if ImageEngine.supported.contains(target), MediaEngine.audioTargets.contains(detected) {
            return "This is a sound file, not a picture — it cannot become a .\(target)."
        }
        // A video or a sound file is not a document either.
        if DocumentEngine.supported.contains(target), MediaEngine.supported.contains(detected) {
            return "This is a \(MediaEngine.videoTargets.contains(detected) ? "video" : "sound") file — it cannot become a document."
        }
        return nil
    }

    /// Whether a freshly written file really is the format its name promises.
    /// Families are accepted as a group (ZIP documents, ISO-BMFF media, plain text); an
    /// unrecognised signature is never treated as a mismatch.
    static func accepts(actual: String, target: String) -> Bool {
        if actual == target { return true }
        switch target {
        case "docx", "odt", "epub": return actual == "zip"
        case "txt", "md", "markdown", "html", "tex": return actual == "text" || actual == "rtf"
        case "mp4", "mov", "m4v", "m4a": return ["mp4", "mov", "m4v", "m4a"].contains(actual)
        case "aac": return actual == "aac" || actual == "m4a"
        case "heic", "avif": return actual == "heic" || actual == "avif"
        default: return false
        }
    }

    /// True when the file already is the format its (new) name asks for.
    ///
    /// The name alone is not evidence: `scan.tiff` renamed `scan.pdf` carries `.pdf` but holds TIFF
    /// bytes, and must still be converted. So the bytes decide, except for the families the sniffer
    /// reports generically (ZIP containers, plain text, ISO-BMFF video), where the extension is.
    static func alreadyMatches(detected: String?, target: String, extensionMatches: Bool) -> Bool {
        guard let detected else { return extensionMatches }
        if detected == target { return true }
        guard extensionMatches else { return false }
        switch detected {
        case "text": return ["txt", "md", "markdown", "rtf", "html", "tex"].contains(target)
        case "zip": return ["docx", "odt", "epub"].contains(target)
        case "mp4", "mov", "m4v": return ["mp4", "mov", "m4v"].contains(target)
        default: return false
        }
    }

    static func detect(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 1024), !data.isEmpty else { return nil }
        let bytes = [UInt8](data)

        func ascii(_ start: Int, _ length: Int) -> String {
            let end = min(start + length, bytes.count)
            guard start < end else { return "" }
            return String(decoding: bytes[start..<end], as: UTF8.self)
        }

        // Every magic-number check below reads at least 12 bytes, so a shorter file can only be
        // plain text. (A 5-byte `todo.txt` must still count as text rather than "unknown".)
        if bytes.count >= 12 {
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
            if bytes[0] == 0x00, bytes[1] == 0x00, bytes[2] == 0x01, bytes[3] == 0x00 { return "ico" }
            if ascii(0, 4) == "FORM", ascii(8, 4) == "AIFF" || ascii(8, 4) == "AIFC" { return "aiff" }
            if ascii(0, 4) == "%PDF" { return "pdf" }
            if ascii(0, 4) == "8BPS" { return "psd" }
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
                case "M4V ", "M4VH", "M4VP":
                    return "m4v"
                default:
                    return "mp4"
                }
            }
        }
        // SVG is XML text, so it has to be recognised before the generic text rule.
        let head = String(decoding: bytes, as: UTF8.self).lowercased()
        if head.hasPrefix("<svg") || (head.hasPrefix("<?xml") && head.contains("<svg") && !head.contains("<html")) {
            return "svg"
        }
        // Anything that is plainly text (markdown, txt, rtf, html…) is a document, never a picture.
        if !bytes.contains(0), let text = String(bytes: bytes, encoding: .utf8),
           text.contains(where: { $0.isLetter || $0.isNumber }) {
            return "text"
        }
        return nil
    }
}
