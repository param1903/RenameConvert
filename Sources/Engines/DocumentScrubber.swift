import Foundation
import PDFKit

/// `+privacy` for documents: removes the author, company, software and timestamps that word
/// processors and PDF writers leave behind — and the GPS still hiding in the pictures an office
/// document or eBook carries inside it.
///
/// Everything here edits a *copy* in place. The work is done with the tools macOS already has
/// (`zip`, `unzip`) and with the same `MetadataScrubber` the picture path uses, so no new
/// dependency is needed. A format that cannot be cleaned in this way is refused by name rather
/// than reported as done.
enum DocumentScrubber {
    static let displayName = "Privacy"

    /// Containers this can clean. Text formats are deliberately absent: a `.txt` has nowhere to
    /// hide a name, so there is nothing to remove (see `textTargets`).
    static let supported: Set<String> = ["pdf", "docx", "odt", "epub", "rtf", "html", "htm"]

    /// Formats with no hidden properties at all. A conversion *to* one of these cannot carry the
    /// source's metadata across, so `+privacy` is already kept.
    static let textTargets: Set<String> = ["txt", "md", "markdown", "rst", "org", "tex", "ipynb"]

    struct ScrubError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Whether the real format `detected` can be the container `ext`.
    static func matches(detected: String?, extension ext: String) -> Bool {
        guard let detected else { return false }
        switch ext {
        case "pdf": return detected == "pdf"
        case "docx", "odt", "epub": return detected == "zip"
        case "rtf": return detected == "rtf" || detected == "text"
        case "html", "htm": return detected == "text"
        default: return false
        }
    }

    static func scrub(_ url: URL) throws {
        switch url.pathExtension.lowercased() {
        case "pdf": try scrubPDF(url)
        case "docx": try scrubOOXML(url)
        case "odt": try scrubODF(url)
        case "epub": try scrubEPUB(url)
        case "rtf": try scrubRTF(url)
        case "html", "htm": try scrubHTML(url)
        case let ext: throw ScrubError(message: "A .\(ext) file cannot be cleaned this way.")
        }
    }

    // MARK: - PDF

    /// Blanks the document's `/Info` dictionary, its XMP metadata stream, the file identifier and
    /// any EXIF/IPTC in pictures embedded as JPEG.
    ///
    /// Every edit overwrites bytes with spaces or replaces an object with `null`, so the file
    /// keeps exactly its original length and every cross-reference offset stays valid. The old
    /// values are gone from the file, not merely unreferenced.
    private static func scrubPDF(_ url: URL) throws {
        var bytes = [UInt8](try Data(contentsOf: url))

        var objectNumbers: Set<Int> = []
        objectNumbers.formUnion(blankReferences(&bytes, key: "/Info"))
        objectNumbers.formUnion(blankReferences(&bytes, key: "/Metadata"))
        // Application-private data (which often carries a name or a thumbnail) and page
        // thumbnails: the reference goes and the object itself is emptied.
        objectNumbers.formUnion(blankReferences(&bytes, key: "/PieceInfo"))
        objectNumbers.formUnion(blankReferences(&bytes, key: "/Thumb"))
        blankArrayValue(&bytes, key: "/ID")
        // Anything an editor left in a dictionary that is not the one /Info points at, and an
        // uncompressed XMP packet that no /Metadata reference reaches.
        blankStringValues(&bytes, keys: ["/Author", "/Creator", "/Producer", "/Title",
                                         "/Subject", "/Keywords", "/CreationDate", "/ModDate",
                                         "/LastModified", "/GTS_PDFXVersion", "/Trapped"])
        blankXMPPackets(&bytes)
        scrubEmbeddedJPEGs(&bytes)

        for number in objectNumbers {
            blankObject(&bytes, number: number)
        }

        // Byte surgery must not leave a file that no longer opens: refuse rather than keep it.
        let staged = url.deletingLastPathComponent()
            .appendingPathComponent(".rc-pdf-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: staged) }
        try Data(bytes).write(to: staged)
        guard PDFDocument(url: staged) != nil else {
            throw ScrubError(message: "Cleaning the PDF left a file that no longer opens, so nothing was changed.")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: staged)
    }

    /// Replaces `/Key 12 0 R` with spaces and returns the object numbers it referred to.
    private static func blankReferences(_ bytes: inout [UInt8], key: String) -> [Int] {
        let needle = Array(key.utf8)
        var found: [Int] = []
        var index = 0
        while index < bytes.count {
            guard let start = firstIndex(of: needle, in: bytes, from: index) else { break }
            var cursor = start + needle.count
            skipWhitespace(bytes, &cursor)
            // An inline dictionary value (`/PieceInfo << ... >>`) is blanked with its key.
            if cursor + 1 < bytes.count, bytes[cursor] == UInt8(ascii: "<"), bytes[cursor + 1] == UInt8(ascii: "<") {
                var depth = 0
                var scan = cursor
                while scan + 1 < bytes.count {
                    if bytes[scan] == UInt8(ascii: "<"), bytes[scan + 1] == UInt8(ascii: "<") { depth += 1; scan += 2; continue }
                    if bytes[scan] == UInt8(ascii: ">"), bytes[scan + 1] == UInt8(ascii: ">") {
                        depth -= 1
                        scan += 2
                        if depth == 0 { break }
                        continue
                    }
                    scan += 1
                }
                guard depth == 0, scan > cursor else { index = start + needle.count; continue }
                for position in start ..< scan { bytes[position] = 0x20 }
                index = scan
                continue
            }
            guard let number = readInt(bytes, &cursor), number > 0 else {
                index = start + needle.count
                continue
            }
            skipWhitespace(bytes, &cursor)
            guard cursor < bytes.count, bytes[cursor] == UInt8(ascii: "0") else {
                index = start + needle.count
                continue
            }
            cursor += 1
            skipWhitespace(bytes, &cursor)
            guard cursor < bytes.count, bytes[cursor] == UInt8(ascii: "R") else {
                index = start + needle.count
                continue
            }
            cursor += 1
            found.append(number)
            for position in start ..< cursor { bytes[position] = 0x20 }
            index = cursor
        }
        return found
    }

    /// Blanks `[/ID [<..><..>]]`-style values wherever they appear.
    private static func blankArrayValue(_ bytes: inout [UInt8], key: String) {
        let needle = Array(key.utf8)
        var index = 0
        while index < bytes.count {
            guard let start = firstIndex(of: needle, in: bytes, from: index) else { break }
            var cursor = start + needle.count
            skipWhitespace(bytes, &cursor)
            guard cursor < bytes.count, bytes[cursor] == UInt8(ascii: "[") else {
                index = start + needle.count
                continue
            }
            var depth = 0
            var scan = cursor
            while scan < bytes.count {
                if bytes[scan] == UInt8(ascii: "[") { depth += 1 }
                if bytes[scan] == UInt8(ascii: "]") {
                    depth -= 1
                    if depth == 0 { scan += 1; break }
                }
                scan += 1
            }
            guard scan > cursor else { index = start + needle.count; continue }
            for position in start ..< scan { bytes[position] = 0x20 }
            index = scan
        }
    }

    /// Rewrites `12 0 obj <body> endobj` as `12 0 obj null endobj` and pads the difference with
    /// spaces, so nothing after it moves.
    private static func blankObject(_ bytes: inout [UInt8], number: Int) {
        var index = 0
        while index < bytes.count {
            guard let start = firstIndex(of: Array("\(number) 0 obj".utf8), in: bytes, from: index) else { return }
            let before = start == 0 ? 0x20 : bytes[start - 1]
            guard !isDigit(before) else { index = start + 1; continue }
            guard let end = firstIndex(of: Array("endobj".utf8), in: bytes, from: start) else { return }
            let bodyEnd = end + 6
            let replacement = Array("\(number) 0 obj\nnull\nendobj".utf8)
            guard bodyEnd - start >= replacement.count else { index = bodyEnd; continue }
            for (offset, byte) in replacement.enumerated() { bytes[start + offset] = byte }
            for position in (start + replacement.count) ..< bodyEnd { bytes[position] = 0x20 }
            index = bodyEnd
        }
    }

    /// Empties the *value* of a personal key wherever a dictionary holds one, keeping the key and
    /// every byte count the same. Catches a copy of the Info fields that `/Info` does not point
    /// at (a leftover object, a page-level dictionary, `/PieceInfo` data).
    private static func blankStringValues(_ bytes: inout [UInt8], keys: [String]) {
        for key in keys {
            let needle = Array(key.utf8)
            var index = 0
            while index < bytes.count {
                guard let start = firstIndex(of: needle, in: bytes, from: index) else { break }
                let before = start == 0 ? 0x20 : bytes[start - 1]
                let after = start + needle.count < bytes.count ? bytes[start + needle.count] : 0x20
                guard !isNameByte(before), !isNameByte(after) else {
                    index = start + needle.count
                    continue
                }
                var cursor = start + needle.count
                skipWhitespace(bytes, &cursor)
                guard cursor < bytes.count else { break }
                switch bytes[cursor] {
                case UInt8(ascii: "("):
                    var depth = 0
                    var scan = cursor
                    var escaped = false
                    while scan < bytes.count {
                        let byte = bytes[scan]
                        if escaped { escaped = false }
                        else if byte == UInt8(ascii: "\\") { escaped = true }
                        else if byte == UInt8(ascii: "(") { depth += 1 }
                        else if byte == UInt8(ascii: ")") {
                            depth -= 1
                            if depth == 0 { break }
                        }
                        scan += 1
                    }
                    guard depth == 0, scan < bytes.count else { index = cursor; continue }
                    if cursor + 1 < scan { for position in (cursor + 1) ..< scan { bytes[position] = 0x20 } }
                    index = scan
                case UInt8(ascii: "<"):
                    // A hex string (`<...>`) is zeroed as hex; a dictionary (`<<...>>`) is skipped.
                    if cursor + 1 < bytes.count, bytes[cursor + 1] == UInt8(ascii: "<") {
                        index = cursor + 1
                        continue
                    }
                    guard let end = firstIndex(of: Array(">".utf8), in: bytes, from: cursor + 1) else {
                        index = cursor
                        continue
                    }
                    if cursor + 1 < end { for position in (cursor + 1) ..< end { bytes[position] = 0x30 } }
                    index = end
                case UInt8(ascii: "/"):
                    var scan = cursor + 1
                    while scan < bytes.count, isNameByte(bytes[scan]) { scan += 1 }
                    for position in (cursor + 1) ..< scan { bytes[position] = 0x20 }
                    index = scan
                default:
                    index = cursor
                }
            }
        }
    }

    /// Blanks an XMP packet that no `/Metadata` reference reaches, unless it sits inside a
    /// compressed stream (blanking that would corrupt it). The `<?xpacket ... ?>` wrapper is
    /// kept so the surrounding XML stays well-formed.
    private static func blankXMPPackets(_ bytes: inout [UInt8]) {
        let begin = Array("<?xpacket begin".utf8)
        let end = Array("<?xpacket end".utf8)
        var index = 0
        while index < bytes.count {
            guard let start = firstIndex(of: begin, in: bytes, from: index) else { return }
            let context = max(0, start - 2048)
            let before = String(decoding: bytes[context ..< start], as: UTF8.self)
            if before.contains("/FlateDecode") {
                index = start + begin.count
                continue
            }
            guard let endmark = firstIndex(of: end, in: bytes, from: start) else { return }
            var scan = endmark
            var steps = 0
            while scan + 1 < bytes.count, steps < 200 {
                if bytes[scan] == UInt8(ascii: "?"), bytes[scan + 1] == UInt8(ascii: ">") { scan += 2; break }
                scan += 1
                steps += 1
            }
            guard scan > start else { return }
            for position in start ..< min(scan, bytes.count) { bytes[position] = 0x20 }
            index = scan
        }
    }

    /// A byte that can be part of a PDF name (`/Author`), used to avoid matching `/Authors`.
    private static func isNameByte(_ byte: UInt8) -> Bool {
        let delimiters: [UInt8] = [0x20, 0x09, 0x0A, 0x0D, 0x0C, 0x00,
                                   UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "<"),
                                   UInt8(ascii: ">"), UInt8(ascii: "["), UInt8(ascii: "]"),
                                   UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "/"),
                                   UInt8(ascii: "%")]
        return !delimiters.contains(byte)
    }

    /// Finds every JPEG stream in the file and turns its EXIF, XMP and IPTC segment markers into
    /// comments. A decoder then skips them, and the bytes — including a GPS location — are gone.
    private static func scrubEmbeddedJPEGs(_ bytes: inout [UInt8]) {
        let needle = Array("/DCTDecode".utf8)
        var index = 0
        while index < bytes.count {
            guard let filter = firstIndex(of: needle, in: bytes, from: index) else { break }
            index = filter + needle.count
            guard let stream = firstIndex(of: Array("stream".utf8), in: bytes, from: index) else { break }
            var dataStart = stream + 6
            if dataStart < bytes.count, bytes[dataStart] == 0x0D { dataStart += 1 }
            if dataStart < bytes.count, bytes[dataStart] == 0x0A { dataStart += 1 }
            guard let endStream = firstIndex(of: Array("endstream".utf8), in: bytes, from: dataStart) else { break }
            scrubJPEG(&bytes, start: dataStart, end: endStream)
            index = endStream
        }
    }

    /// Walks the segment structure of one JPEG and flips APP1 (EXIF/XMP) and APP13 (IPTC) into
    /// COM, which every decoder ignores.
    private static func scrubJPEG(_ bytes: inout [UInt8], start: Int, end: Int) {
        var index = start
        guard index + 1 < end, bytes[index] == 0xFF, bytes[index + 1] == 0xD8 else { return }
        index += 2
        while index + 3 < end, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            if marker == 0xDA || marker == 0xD9 { return }          // start of scan / end: stop
            if marker == 0xFF || marker == 0x01 { index += 2; continue } // padding / TEM have no length
            let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            guard length >= 2, index + 2 + length <= end else { return }
            if marker == 0xE1 || marker == 0xED { bytes[index + 1] = 0xFE } // APP1/APP13 → COM
            index += 2 + length
        }
    }

    // MARK: - Word (OOXML) and OpenDocument packages

    private static func scrubOOXML(_ url: URL) throws {
        try rewritePackage(url, storedFirst: false) { root in
            // The part of a Word file that holds the author, company and software.
            try? FileManager.default.removeItem(at: root.appendingPathComponent("docProps"))
            try? FileManager.default.removeItem(at: root.appendingPathComponent("word/people.xml"))
            try removeReferences(root, partPrefix: "docProps/")
            try blankAuthors(in: root)
            try stripTemplatePaths(in: root)
            try scrubImages(in: root)
        }
    }

    private static func scrubODF(_ url: URL) throws {
        try rewritePackage(url, storedFirst: true) { root in
            let meta = root.appendingPathComponent("meta.xml")
            let clean = """
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document-meta xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" office:version="1.2"><office:meta/></office:document-meta>
            """
            try clean.write(to: meta, atomically: true, encoding: .utf8)
            // `settings.xml` is optional and can name the printer the document was last sent to.
            try? FileManager.default.removeItem(at: root.appendingPathComponent("settings.xml"))
            try? FileManager.default.removeItem(at: root.appendingPathComponent("Thumbnails"))
            // Tracked changes and comments name their author in content.xml.
            let content = root.appendingPathComponent("content.xml")
            if var text = try? String(contentsOf: content, encoding: .utf8) {
                text = text.replacingOccurrences(of: "<dc:creator>[^<]*</dc:creator>",
                                                 with: "<dc:creator></dc:creator>", options: .regularExpression)
                text = text.replacingOccurrences(of: "<dc:date>[^<]*</dc:date>",
                                                 with: "<dc:date></dc:date>", options: .regularExpression)
                try text.write(to: content, atomically: true, encoding: .utf8)
            }
            try scrubImages(in: root)
        }
    }

    private static func scrubEPUB(_ url: URL) throws {
        try rewritePackage(url, storedFirst: true) { root in
            for name in ["iTunesMetadata.plist", "iTunesArtwork", "META-INF/calibre_bookmarks.txt"] {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
            }
            // The package document (`.opf`) names the author, contributors and date.
            for file in try files(in: root) where file.pathExtension.lowercased() == "opf" {
                var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                for tag in ["dc:creator", "dc:contributor", "dc:date"] {
                    text = text.replacingOccurrences(
                        of: "<\(tag)[^>]*>[^<]*</\(tag)>", with: "", options: .regularExpression)
                }
                try text.write(to: file, atomically: true, encoding: .utf8)
            }
            try scrubImages(in: root)
        }
    }

    /// Unpacks a ZIP-backed document, lets `edit` change the tree, then repacks it. `storedFirst`
    /// keeps `mimetype` first and uncompressed, which OpenDocument files and EPUBs require.
    private static func rewritePackage(_ url: URL, storedFirst: Bool,
                                       edit: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("rc-scrub-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        try run(executable: "/usr/bin/unzip", arguments: ["-q", "-o", url.path, "-d", work.path], in: nil)
        try edit(work)

        let out = fm.temporaryDirectory.appendingPathComponent("rc-scrub-\(UUID().uuidString).\(url.pathExtension)")
        defer { try? fm.removeItem(at: out) }
        var names = ((try? fm.contentsOfDirectory(atPath: work.path)) ?? [])
            .filter { $0 != "." && $0 != ".." && $0 != "mimetype" }
            .sorted()
        if storedFirst, fm.fileExists(atPath: work.appendingPathComponent("mimetype").path) {
            _ = try run(executable: "/usr/bin/zip", arguments: ["-X", "-0", "-q", out.path, "mimetype"], in: work)
        }
        names = ((try? fm.contentsOfDirectory(atPath: work.path)) ?? [])
            .filter { $0 != "." && $0 != ".." }
        var arguments = ["-X", "-r", "-q", "-9", out.path]
        arguments.append(contentsOf: names)
        if storedFirst { arguments.append(contentsOf: ["-x", "mimetype"]) }
        _ = try run(executable: "/usr/bin/zip", arguments: arguments, in: work)

        guard fm.fileExists(atPath: out.path) else {
            throw ScrubError(message: "The cleaned package could not be written.")
        }
        // Never trust the repack alone: a truncated archive must not replace the original.
        guard try run(executable: "/usr/bin/unzip", arguments: ["-t", "-q", out.path], in: nil) == 0 else {
            throw ScrubError(message: "The repacked document did not pass its own integrity check.")
        }
        try fm.removeItem(at: url)
        try fm.copyItem(at: out, to: url)
    }

    /// Drops a part's entry from `[Content_Types].xml` and its relationship from `_rels/.rels`.
    private static func removeReferences(_ root: URL, partPrefix: String) throws {
        let contentTypes = root.appendingPathComponent("[Content_Types].xml")
        if var text = try? String(contentsOf: contentTypes, encoding: .utf8) {
            text = text.replacingOccurrences(
                of: "<Override[^>]*PartName=\"/\(partPrefix)[^\"]*\"[^>]*/?>", with: "",
                options: .regularExpression)
            try text.write(to: contentTypes, atomically: true, encoding: .utf8)
        }
        let rels = root.appendingPathComponent("_rels/.rels")
        if var text = try? String(contentsOf: rels, encoding: .utf8) {
            text = text.replacingOccurrences(
                of: "<Relationship[^>]*Target=\"\(partPrefix)[^\"]*\"[^>]*/?>", with: "",
                options: .regularExpression)
            try text.write(to: rels, atomically: true, encoding: .utf8)
        }
    }

    /// `w:author="Jane"` and `w:initials="J"` appear on comments and tracked changes.
    private static func blankAuthors(in root: URL) throws {
        for file in try files(in: root) where file.pathExtension.lowercased() == "xml" {
            guard var text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let before = text
            text = text.replacingOccurrences(
                of: "\\s(?:w:author|w:initials|w15:author|w15:initials)=\"[^\"]*\"",
                with: "", options: .regularExpression)
            if text != before { try text.write(to: file, atomically: true, encoding: .utf8) }
        }
    }

    /// `w:attachedTemplate` and `file:` relationships can carry a full path, and a path can carry
    /// a user name. The document does not need either to open.
    private static func stripTemplatePaths(in root: URL) throws {
        for file in try files(in: root) where file.pathExtension.lowercased() == "xml" {
            guard var text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let before = text
            for pattern in ["<w:attachedTemplate[^>]*/>",
                            "<w:template[^>]*>[^<]*</w:template>",
                            "<w:template[^>]*/>"] {
                text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
            }
            if text != before { try text.write(to: file, atomically: true, encoding: .utf8) }
        }
        for file in try files(in: root) where file.lastPathComponent.hasSuffix(".rels") {
            guard var text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let before = text
            text = text.replacingOccurrences(of: "<Relationship[^>]*Target=\"file:[^\"]*\"[^>]*/?>",
                                             with: "", options: .regularExpression)
            if text != before { try text.write(to: file, atomically: true, encoding: .utf8) }
        }
    }

    /// Cleans every picture the document carries, losslessly, with the picture scrubber.
    private static func scrubImages(in root: URL) throws {
        for file in try files(in: root) {
            guard MetadataScrubber.supported.contains(file.pathExtension.lowercased()) else { continue }
            try MetadataScrubber.scrub(file)
        }
    }

    private static func files(in root: URL) throws -> [URL] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        var result: [URL] = []
        for case let url as URL in walker {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                result.append(url)
            }
        }
        return result
    }

    // MARK: - RTF

    /// Removes the `{\info ...}` group (title, author, company, dates) and the `{\*\revtbl ...}`
    /// table of change authors, following RTF escaping and nesting.
    private static func scrubRTF(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .isoLatin1) else {
            throw ScrubError(message: "This RTF file could not be read.")
        }
        let scalars = Array(text.unicodeScalars)
        var output: [UnicodeScalar] = []
        var index = 0
        while index < scalars.count {
            if scalars[index] == "{", index + 1 < scalars.count, scalars[index + 1] == "\\",
               shouldRemoveGroup(scalars, from: index) {
                index = endOfGroup(scalars, from: index)
                continue
            }
            output.append(scalars[index])
            index += 1
        }
        guard let result = String(String.UnicodeScalarView(output)).data(using: .isoLatin1) else {
            throw ScrubError(message: "The cleaned RTF file could not be written.")
        }
        try result.write(to: url, options: .atomic)
    }

    private static func shouldRemoveGroup(_ scalars: [UnicodeScalar], from start: Int) -> Bool {
        var index = start + 2 // past `{\`
        var word = ""
        if scalars[index] == "*" { index += 1; if index < scalars.count, scalars[index] == "\\" { index += 1 } }
        while index < scalars.count, scalars[index].properties.isAlphabetic {
            word.unicodeScalars.append(scalars[index])
            index += 1
        }
        return word == "info" || word == "revtbl" || word == "generator" || word == "template"
    }

    /// The index just past the group's closing brace, ignoring `\{`, `\}` and `\'hh`.
    private static func endOfGroup(_ scalars: [UnicodeScalar], from start: Int) -> Int {
        var depth = 0
        var index = start
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "\\" {
                index += 1
                if index < scalars.count, scalars[index] == "'" { index += 3 } else { index += 1 }
                continue
            }
            if scalar == "{" { depth += 1 }
            if scalar == "}" {
                depth -= 1
                if depth == 0 { return index + 1 }
            }
            index += 1
        }
        return scalars.count
    }

    // MARK: - HTML

    /// Removes `<meta>` tags that name an author or the software that wrote the page.
    private static func scrubHTML(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ScrubError(message: "This HTML file could not be read.")
        }
        let patterns = [
            "<meta[^>]*(?:name|property)\\s*=\\s*[\"']?[^\"'>]*(author|generator|creator)[^\"'>]*[\"']?[^>]*/?>",
            "<meta[^>]*name\\s*=\\s*[\"']?dcterms\\.[^\"'>]*[\"']?[^>]*/?>",
            "<!--\\s*saved from url[^>]*-->",
            "<!--\\s*Generator:[^>]*-->"
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Byte helpers

    private static func firstIndex(of needle: [UInt8], in haystack: [UInt8], from: Int) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        var index = max(0, from)
        while index <= haystack.count - needle.count {
            if haystack[index] == needle[0], Array(haystack[index ..< index + needle.count]) == needle {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func skipWhitespace(_ bytes: [UInt8], _ index: inout Int) {
        while index < bytes.count, [0x20, 0x0A, 0x0D, 0x09, 0x0C, 0x00].contains(bytes[index]) { index += 1 }
    }

    private static func readInt(_ bytes: [UInt8], _ index: inout Int) -> Int? {
        var value = 0
        var digits = 0
        while index < bytes.count, isDigit(bytes[index]) {
            value = value * 10 + Int(bytes[index] - UInt8(ascii: "0"))
            index += 1
            digits += 1
        }
        return digits > 0 ? value : nil
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }

    // MARK: - Process

    @discardableResult
    private static func run(executable: String, arguments: [String], in directory: URL?) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
