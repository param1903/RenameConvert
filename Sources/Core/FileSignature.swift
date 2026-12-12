import Foundation

/// Reads the first bytes of a file to find what it really is.
/// Used to skip ordinary renames (`photo.jpg` → `holiday.jpg` needs no conversion).
enum FileSignature {
    /// Plain-language refusals for pairings no engine can handle, or nil when the pair is fine.
    /// `transcribes` is set when a recording is being turned into text on purpose, so the
    /// "sound cannot become a document" rule steps aside for the speech engine.
    static func refusal(source: URL, detected: String?, target: String, stem: String, hasOCR: Bool,
                        transcribes: Bool = false) -> String? {
        // A picture has no sound, so it cannot become a recording. FFmpeg would only fail
        // with a raw error code; say what is really wrong.
        if MediaEngine.audioTargets.contains(target), detected.map(ImageEngine.readable.contains) == true {
            return "This is a picture, and a picture has no sound — it cannot become a .\(target) file."
        }
        // FFmpeg can open pictures and media, but not documents or drawings. Without this the
        // user sees "FFmpeg failed with exit code 183" instead of the reason.
        // Text-to-speech is the exception: documents become audio through the synthesizer,
        // not FFmpeg (the checks below still refuse spreadsheets and archives).
        if MediaEngine.supported.contains(target), !ffmpegCanRead(detected),
           !(MediaEngine.audioTargets.contains(target) && SpeechSynthesisEngine.canReadText(detected)) {
            if detected == nil {
                return "RenameConvert cannot tell what this file is, so it cannot be turned into a .\(target) file."
            }
            let kind = detected == "svg" ? "drawing" : "document"
            return "This is a \(kind) — it cannot become a .\(target) file."
        }
        guard let detected else { return nil }
        if detected == "zip" {
            switch DocumentEngine.zipFormat(source) {
            case "xlsx":
                return "This is an Excel workbook. RenameConvert cannot convert spreadsheets — open it in Numbers or Excel and export a PDF."
            case "pptx":
                return "This is a PowerPoint deck. RenameConvert cannot convert presentations — open it in Keynote or PowerPoint and export a PDF."
            case nil:
                return "This is a ZIP archive, not a document RenameConvert can read. Unzip it first, then rename the file inside."
            default:
                break
            }
        }
        // Text out of a photo needs the OCR modifier; everything else wraps the picture.
        if detected == "svg", VisionEngine.textTargets.contains(target) {
            return "An SVG drawing has no text layer to read. Convert it to .png or .pdf instead."
        }
        if ImageEngine.readable.contains(detected), VisionEngine.textTargets.contains(target), !hasOCR {
            return "To read text out of an image, rename it to \(stem)+ocr.\(target)"
        }
        // Sound has no picture to give; video gives a frame instead.
        if ImageEngine.supported.contains(target), MediaEngine.audioTargets.contains(detected) {
            return "This is a sound file, not a picture — it cannot become a .\(target)."
        }
        // A video or a sound file is not a document either — unless it is being listened to.
        if !transcribes, DocumentEngine.supported.contains(target), MediaEngine.readable.contains(detected) {
            return "This is a \(MediaEngine.videoTargets.contains(detected) ? "video" : "sound") file — it cannot become a document."
        }
        return nil
    }

    /// Whether FFmpeg can open this kind of file at all.
    ///
    /// Pictures and media yes; documents, PDFs, notebooks and SVG drawings no. (ImageMagick
    /// reads an SVG, FFmpeg does not.)
    static func ffmpegCanRead(_ detected: String?) -> Bool {
        guard let detected else { return false }
        if MediaEngine.readable.contains(detected) { return true }
        if ImageEngine.readable.contains(detected) { return detected != "svg" }
        return false
    }

    /// Whether a freshly written file really is the format its name promises.
    /// Families are accepted as a group (ZIP documents, ISO-BMFF media, plain text); an
    /// unrecognised signature is never treated as a mismatch.
    static func accepts(actual: String, target: String) -> Bool {
        if actual == target { return true }
        switch target {
        case "docx", "odt", "epub": return actual == "zip"
        // Every plain-text target is text: Markdown, reStructuredText, Org, TeX, RTF, HTML.
        // Leaving one out made the app throw away a perfectly good conversion and claim
        // "the output is a TEXT file, not .rst".
        case "txt", "md", "markdown", "html", "tex", "rtf", "rst", "org":
            return actual == "text" || actual == "rtf"
        case "ipynb": return actual == "text" || actual == "ipynb"
        case "mp4", "mov", "m4v", "m4a": return ["mp4", "mov", "m4v", "m4a"].contains(actual)
        case "aac": return actual == "aac" || actual == "m4a"
        case "ogg", "opus": return actual == "ogg" || actual == "opus"
        case "heic", "avif": return actual == "heic" || actual == "avif"
        default: return false
        }
    }

    /// True when the file already is the format its (new) name asks for.
    ///
    /// The name alone is not evidence: `scan.tiff` renamed `scan.pdf` carries `.pdf` but holds TIFF
    /// bytes, and must still be converted. So the bytes decide, except for the families the sniffer
    /// reports generically (ZIP containers and plain text), where the extension is.
    ///
    /// ISO-BMFF video is *not* one of those families any more: `mp4`, `mov` and `m4v` are told
    /// apart from the `ftyp` brand, so `.mov` renamed `.mp4` is a real container change and the
    /// planner remuxes it instead of silently accepting the old bytes.
    static func alreadyMatches(source: URL, detected: String?, target: String, extensionMatches: Bool) -> Bool {
        guard let detected else { return extensionMatches }
        if detected == target { return true }
        if detected == "text" {
            // Plain text spans several real formats. Ask the bytes whether they already are
            // the one the new name promises, so Markdown renamed `.html` really converts —
            // and a LaTeX file renamed `.tex` is left alone rather than mangled.
            switch target {
            case "html":
                let text = head(source).lowercased()
                return text.contains("<html") || text.contains("<!doctype html")
            case "rtf":
                return head(source).hasPrefix("{\\rtf")
            case "tex":
                return DocumentEngine.isLaTeX(source)
            default:
                // Plain text is lenient about txt/md/markdown — they are all the same bytes.
                // LaTeX is the exception: it *looks* like plain text, but it is not Markdown,
                // and Pandoc cannot read it, so the app cannot make it what the name promises.
                // Claiming "already matches" here would quietly rename a LaTeX file to `.md`.
                if DocumentEngine.isLaTeX(source) { return false }
                return DocumentEngine.plainTextTargets.contains(target)
            }
        }
        guard extensionMatches else { return false }
        switch detected {
        case "zip": return DocumentEngine.zipFormat(source) == target
        default: return false
        }
    }

    /// The first stretch of a file as text, for the format checks above.
    private static func head(_ url: URL, bytes: Int = 2048) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: bytes)) ?? Data(), as: UTF8.self)
    }

    /// The last stretch of a file as text. Pandoc writes a notebook's "nbformat" at the end,
    /// after the cells — which can be long when a picture is embedded.
    private static func tail(_ url: URL, bytes: Int = 4096) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return "" }
        // Subtract only when the file is actually larger: UInt64 underflow traps here
        // (a 3.8 KB notebook crashed validation in the 2026-12-10 matrix run).
        let offset = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? handle.seek(toOffset: offset)
        return String(decoding: (try? handle.read(upToCount: bytes)) ?? Data(), as: UTF8.self)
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
            if ascii(0, 4) == "OggS" {
                return ascii(28, 8) == "OpusHead" ? "opus" : "ogg"
            }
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
            if bytes[0] == 0x30, bytes[1] == 0x26, bytes[2] == 0xB2, bytes[3] == 0x75 { return "wmv" }
            if ascii(0, 3) == "FLV" { return "flv" }
            if bytes[0] == 0x47, bytes[188] == 0x47 { return "ts" }
            if bytes[0] == 0xD0, bytes[1] == 0xCF, bytes[2] == 0x11, bytes[3] == 0xE0 { return "doc" }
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
        // A Jupyter notebook is JSON that pandoc can read; catch it before the text rule.
        // Pandoc writes "cells" first and "nbformat" last, so a notebook with an embedded
        // picture pushes "nbformat" past the first kilobyte — the tail has to be read too.
        let head = String(decoding: bytes, as: UTF8.self)
        if head.contains("\"cells\"") && (head.contains("\"nbformat\"") || tail(url).contains("\"nbformat\"")) {
            return "ipynb"
        }
        // SVG is XML text, so it has to be recognised before the generic text rule.
        let lowerHead = head.lowercased()
        if lowerHead.hasPrefix("<svg") || (lowerHead.hasPrefix("<?xml") && lowerHead.contains("<svg") && !lowerHead.contains("<html")) {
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
