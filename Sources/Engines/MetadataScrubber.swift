import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

/// Removes the metadata that identifies a person or a device, without losing picture quality.
/// Exposure, lens and orientation are kept: they describe the photograph, not the photographer.
///
/// Two facts learned the hard way (2026-12-03), both verified against a real GPS photo:
///
/// - ImageMagick cannot delete a single EXIF tag. It only knows `-strip`, which also removes
///   the camera settings and the colour profile, so this runs as a second pass over its output.
/// - ImageIO's `CGImageDestinationCopyImageSource` ignores tag removals: editing a mutable copy
///   of the source metadata lets the original EXIF block through untouched. A **fresh** metadata
///   object containing only the kept tags does work, and copies the compressed pixels through
///   unchanged (zero differing pixels). PNG is the exception — it keeps its `eXIf` chunk no
///   matter what, so its metadata chunks are removed by hand first. PNG is lossless, so the
///   re-encode that follows costs nothing.
enum MetadataScrubber {
    struct ScrubError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Formats that need a rewrite. Three routes:
    ///
    /// - ImageIO lossless rewrite: jpg, tiff, heic (pixels copied, only metadata changes).
    /// - PNG chunk surgery (`exif`, text chunks), then the rewrite.
    /// - Container surgery, because macOS cannot rewrite these at all: WebP (RIFF chunks), AVIF
    ///   (ISO-BMFF metadata items) and GIF (application/comment extensions). The wrapper's
    ///   metadata is emptied in place, so the pixels are byte-identical.
    static let rewritten: Set<String> = [
        "jpg", "jpeg", "png", "tiff", "tif", "heic", "webp", "avif", "gif"
    ]

    /// Formats with **nowhere** to keep EXIF, XMP, IPTC or a comment: a BMP is a header of sizes
    /// and colour info followed by pixels, and an ICO is a directory of such pictures. A
    /// conversion to one of these is already clean, so it is not rewritten — it is only *checked*
    /// (`leak`), in case a writer smuggled something into a PNG payload inside the icon.
    static let noMetadata: Set<String> = ["bmp", "ico"]

    static let supported: Set<String> = rewritten.union(noMetadata)

    /// What describes the photograph rather than the photographer. Everything not here is
    /// dropped — dates, camera, serials, author, software, and all of XMP/IPTC.
    static let keeping: [String] = [
        "exif:ExposureTime", "exif:FNumber", "exif:ExposureProgram", "exif:ExposureBiasValue",
        "exif:ISOSpeedRatings", "exif:MaxApertureValue", "exif:FocalLength",
        "exif:FocalLenIn35mmFilm", "exif:LensModel", "exif:LensMake",
        "exif:MeteringMode", "exif:Flash", "exif:WhiteBalance", "exif:LightSource",
        "exif:ColorSpace", "exif:PixelXDimension", "exif:PixelYDimension",
        "exif:ExifVersion", "exif:FlashPixVersion", "exif:ComponentsConfiguration",
        "exif:SceneCaptureType", "exif:SceneType", "exif:FileSource", "exif:ExposureMode",
        "exif:CustomRendered", "exif:DigitalZoomRatio", "exif:Contrast", "exif:Saturation",
        "exif:Sharpness", "exif:GainControl", "exif:SubjectDistRange",
        "tiff:Orientation", "tiff:XResolution", "tiff:YResolution", "tiff:ResolutionUnit"
    ]

    /// Whatever still identifies someone, named for the message. Checked on the file that
    /// would be kept, never on the intent.
    static func leak(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        else { return nil }

        if properties[kCGImagePropertyGPSDictionary as String] != nil { return "GPS" }
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        if tiff[kCGImagePropertyTIFFMake as String] != nil { return "the camera make" }
        if tiff[kCGImagePropertyTIFFModel as String] != nil { return "the camera model" }
        if tiff[kCGImagePropertyTIFFArtist as String] != nil { return "the author" }
        if tiff[kCGImagePropertyTIFFDateTime as String] != nil { return "the date" }
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        if exif[kCGImagePropertyExifDateTimeOriginal as String] != nil { return "the date taken" }
        if exif[kCGImagePropertyExifUserComment as String] != nil { return "a comment" }
        if exif[kCGImagePropertyExifMakerNote as String] != nil { return "the maker note" }

        // A sidecar that came back despite being excluded is a leak waiting to happen.
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            var sidecar: String?
            CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { path, _ in
                let name = path as String
                if ["xmp:", "iptc:", "photoshop:", "dc:"].contains(where: { name.hasPrefix($0) }) {
                    sidecar = name
                    return false
                }
                return true
            }
            if sidecar != nil { return "a metadata sidecar" }
        }
        return nil
    }

    static func scrub(_ url: URL) throws {
        switch url.pathExtension.lowercased() {
        case "webp":
            try scrubWebP(url)
            return try verify(url, format: "WebP")
        case "avif":
            try scrubAVIF(url)
            return try verify(url, format: "AVIF")
        case "gif":
            try scrubGIF(url)
            return try verify(url, format: "GIF")
        case "bmp", "ico":
            // Nothing to remove: a BMP has no metadata field, and an ICO is a directory of
            // pictures. Prove the file opens and carries nothing, rather than rewriting it.
            // (An ICO may hold a PNG payload, and a PNG *can* carry EXIF — so this is a real
            // check, not a formality.)
            let format = url.pathExtension.lowercased()
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetCount(source) > 0,
                  CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else {
                throw ScrubError(message: "This .\(format) file could not be opened, so its contents were not checked.")
            }
            if let remaining = leak(url) {
                throw ScrubError(message: "This .\(format) file still carries \(remaining) inside a picture it holds, and this format cannot be rewritten, so it was not changed.")
            }
            return
        default:
            break
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ScrubError(message: "Could not read the converted picture to clean its metadata.")
        }
        // No metadata at all: nothing to remove and no reason to touch the file.
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return }

        let kept = CGImageMetadataCreateMutable()
        for path in keeping {
            guard let tag = CGImageMetadataCopyTagWithPath(metadata, nil, path as CFString) else { continue }
            CGImageMetadataSetTagWithPath(kept, nil, path as CFString, tag)
        }

        let result = replacing(url)
        defer { try? FileManager.default.removeItem(at: result) }

        if url.pathExtension.lowercased() == "png" {
            // The PNG writer copies the source's eXIf chunk whatever it is told, so a filter
            // cannot be applied. Removing the chunks by hand is the only reliable route; PNG
            // is lossless, so the pixels survive untouched. Camera settings are not kept —
            // there is nowhere to put them that ImageIO will honour. Said in the docs.
            try stripPNGChunks(url, to: result)
        } else {
            try rewriteImage(url, metadata: kept, to: result)
        }

        if let remaining = leak(result) {
            throw ScrubError(message: "The picture still carries \(remaining) after cleaning, so nothing was kept.")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: result)
    }

    // MARK: - Container formats

    /// Confirms a scrubbed picture still opens. Container surgery edits bytes directly, so a
    /// wrong offset would leave a file that no longer parses; this refuses instead of keeping it,
    /// and the leak check below proves the metadata really went.
    private static func verify(_ url: URL, format: String) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else {
            throw ScrubError(message: "Cleaning the \(format) metadata left a file that no longer opens, so nothing was kept.")
        }
        if let remaining = leak(url) {
            throw ScrubError(message: "The \(format) still carries \(remaining) after cleaning, so nothing was kept.")
        }
    }

    /// WebP: RIFF chunks. `EXIF` and `XMP ` are renamed to the unknown `JUNK` chunk and their
    /// payload zeroed; the matching flags in `VP8X` are cleared. `VP8 `/`VP8L`, `ALPH`, `ICCP`,
    /// `ANIM`/`ANMF` are untouched, so the picture is byte-identical.
    private static func scrubWebP(_ url: URL) throws {
        var data = [UInt8](try Data(contentsOf: url))
        guard data.count > 12, ascii(data, 0, 4) == "RIFF", ascii(data, 8, 4) == "WEBP" else {
            throw ScrubError(message: "This file is not a valid WebP, so its metadata was not touched.")
        }
        var changed = false
        var offset = 12
        while offset + 8 <= data.count {
            let size = Int(le32(data, offset + 4))
            let payload = offset + 8
            guard size >= 0, payload + size <= data.count else { break }
            let id = ascii(data, offset, 4)
            if id == "EXIF" || id == "XMP " {
                setASCII(&data, offset, "JUNK")
                for index in payload ..< payload + size { data[index] = 0 }
                changed = true
            }
            if id == "VP8X", size >= 1, data[payload] & 0x0C != 0 {
                data[payload] &= ~0x0C // clear the EXIF (0x08) and XMP (0x04) flags
                changed = true
            }
            offset = payload + size + (size % 2) // RIFF pads to an even length
        }
        if changed { try replaceWithVerified(Data(data), to: url, format: "WebP") }
    }

    /// AVIF: metadata is an ISO-BMFF item whose bytes live in `mdat`. The `Exif` item is found
    /// through `iinf`, its extents through `iloc`, and those bytes are zeroed. A `uuid` box
    /// carrying Exif/XMP (some writers) is emptied too. No box is resized, so every offset stays
    /// valid.
    private static func scrubAVIF(_ url: URL) throws {
        var data = [UInt8](try Data(contentsOf: url))
        var changed = false
        var wanted: Set<Int> = []
        var metadataTypeOffsets: [Int] = []
        var offset = 0
        while offset + 8 <= data.count {
            let (size, header) = boxSize(data, at: offset)
            let type = ascii(data, offset + 4, 4)
            guard size >= header, offset + size <= data.count else { break }
            if type == "uuid", size >= header + 16 {
                let extended = offset + header
                if isMetadataUUID(data, at: extended) {
                    for index in extended ..< offset + size { data[index] = 0 }
                    changed = true
                }
            }
            if type == "meta" {
                collectMetadataItems(data, from: offset + header + 4, to: offset + size,
                                     into: &wanted, typeOffsets: &metadataTypeOffsets)
            }
            offset += size
        }
        if !wanted.isEmpty {
            for (start, length) in itemRanges(data, wanted: wanted)
            where length > 0 && start + length <= data.count {
                for index in start ..< start + length { data[index] = 0 }
                changed = true
            }
            // Rename the item's own type as well, so readers do not report an (empty) Exif or
            // XMP profile at all. The bytes are already gone; this removes the label.
            for offset in metadataTypeOffsets {
                setASCII(&data, offset, "zzzz")
                changed = true
            }
        }
        if changed { try replaceWithVerified(Data(data), to: url, format: "AVIF") }
    }

    /// GIF: application extensions (the `XMP DataXMP` block) and comment extensions are emptied.
    /// The `NETSCAPE2.0` loop block is left alone, so an animation keeps looping.
    private static func scrubGIF(_ url: URL) throws {
        var data = [UInt8](try Data(contentsOf: url))
        guard data.count > 13, ascii(data, 0, 3) == "GIF" else {
            throw ScrubError(message: "This file is not a valid GIF, so its metadata was not touched.")
        }
        var offset = 6
        let screen = data[offset + 4]
        offset += 7
        if screen & 0x80 != 0 { offset += 3 * (1 << (Int(screen & 0x07) + 1)) }
        var changed = false

        while offset < data.count {
            let block = data[offset]
            if block == 0x3B { break } // trailer
            if block == 0x21, offset + 2 <= data.count {
                let label = data[offset + 1]
                var cursor = offset + 2
                if label == 0xFF, cursor < data.count {
                    let length = Int(data[cursor])
                    let idStart = cursor + 1
                    if length == 11, idStart + 11 <= data.count, ascii(data, idStart, 11).hasPrefix("XMP") {
                        for index in idStart ..< idStart + 11 { data[index] = 0 }
                        changed = true
                    }
                    cursor = idStart + length
                }
                while cursor < data.count, data[cursor] != 0 {
                    let length = Int(data[cursor])
                    let start = cursor + 1
                    guard start + length <= data.count else { break }
                    if label == 0xFE { // comment: the text can name the author
                        for index in start ..< start + length { data[index] = 0 }
                        changed = true
                    }
                    cursor = start + length
                }
                offset = cursor + 1
                continue
            }
            if block == 0x2C, offset + 10 <= data.count { // image descriptor
                let packed = data[offset + 9]
                var cursor = offset + 10
                if packed & 0x80 != 0 { cursor += 3 * (1 << (Int(packed & 0x07) + 1)) }
                guard cursor < data.count else { break }
                cursor += 1 // LZW minimum code size
                while cursor < data.count, data[cursor] != 0 { cursor += 1 + Int(data[cursor]) }
                offset = cursor + 1
                continue
            }
            break
        }
        if changed { try replaceWithVerified(Data(data), to: url, format: "GIF") }
    }

    // MARK: - AVIF item parsing

    private static func boxSize(_ data: [UInt8], at offset: Int) -> (Int, Int) {
        guard offset + 8 <= data.count else { return (0, 8) }
        let size32 = Int(be32(data, offset))
        if size32 == 1, offset + 16 <= data.count { return (Int(be64(data, offset + 8)), 16) }
        if size32 == 0 { return (data.count - offset, 8) }
        return (size32, 8)
    }

    private static func isMetadataUUID(_ data: [UInt8], at offset: Int) -> Bool {
        guard offset + 16 <= data.count else { return false }
        if ascii(data, offset, 4) == "Exif" { return true }
        let adobe: [UInt8] = [0xBE, 0x7A, 0xCF, 0xCB, 0x97, 0xA9, 0x42, 0xE8,
                              0x9C, 0x71, 0x99, 0x94, 0x91, 0xE3, 0xAF, 0xAC]
        return Array(data[offset ..< offset + 16]) == adobe
    }

    /// Walks `meta` for `iinf`, collecting the item IDs whose type is `Exif` or an XML mime type.
    private static func collectMetadataItems(_ data: [UInt8], from start: Int, to end: Int,
                                             into wanted: inout Set<Int>,
                                             typeOffsets: inout [Int]) {
        var offset = start
        while offset + 8 <= end {
            let (size, header) = boxSize(data, at: offset)
            let type = ascii(data, offset + 4, 4)
            guard size >= header, offset + size <= end else { break }
            if type == "iinf" {
                collectInfoEntries(data, from: offset + header + 4, to: offset + size,
                                   into: &wanted, typeOffsets: &typeOffsets)
            }
            offset += size
        }
    }

    private static func collectInfoEntries(_ data: [UInt8], from start: Int, to end: Int,
                                           into wanted: inout Set<Int>,
                                           typeOffsets: inout [Int]) {
        guard start + 2 <= end else { return }
        let version = data[start - 4]
        var offset = start + (version == 0 ? 2 : 4)
        while offset + 8 <= end {
            let (size, header) = boxSize(data, at: offset)
            let type = ascii(data, offset + 4, 4)
            guard size >= header, offset + size <= end else { break }
            if type == "infe" {
                readInfoEntry(data, at: offset + header, to: offset + size,
                              into: &wanted, typeOffsets: &typeOffsets)
            }
            offset += size
        }
    }

    private static func readInfoEntry(_ data: [UInt8], at start: Int, to end: Int,
                                      into wanted: inout Set<Int>,
                                      typeOffsets: inout [Int]) {
        guard start + 4 <= end else { return }
        let version = data[start]
        guard version >= 2, start + 12 <= end else { return }
        var offset = start + 4
        let identifier = Int(be16(data, offset))
        offset += 4 // item_ID + protection index
        let type = ascii(data, offset, 4)
        offset += 4
        let typeOffset = offset - 4
        if type == "Exif" {
            wanted.insert(identifier)
            typeOffsets.append(typeOffset)
        } else if type == "mime" {
            offset = skipCString(data, offset, end)
            let contentType = readCString(data, offset, end).lowercased()
            if contentType.contains("xml") {
                wanted.insert(identifier)
                typeOffsets.append(typeOffset)
            }
        }
    }

    /// Absolute file ranges for the wanted items, from every `iloc` (top level or inside `meta`),
    /// with construction method 0 (the file itself) and data reference 0.
    private static func itemRanges(_ data: [UInt8], wanted: Set<Int>) -> [(Int, Int)] {
        var ranges: [(Int, Int)] = []
        func scan(_ start: Int, _ end: Int) {
            var offset = start
            while offset + 8 <= end {
                let (size, header) = boxSize(data, at: offset)
                let type = ascii(data, offset + 4, 4)
                guard size >= header, offset + size <= end else { break }
                if type == "iloc" { ranges += readILoc(data, from: offset + header, to: offset + size, wanted: wanted) }
                if type == "meta" { scan(offset + header + 4, offset + size) }
                offset += size
            }
        }
        scan(0, data.count)
        return ranges
    }

    private static func readILoc(_ data: [UInt8], from start: Int, to end: Int,
                                 wanted: Set<Int>) -> [(Int, Int)] {
        guard start + 8 <= end else { return [] }
        let version = data[start]
        var offset = start + 4
        let sizes = data[offset]
        let offsetSize = Int(sizes >> 4), lengthSize = Int(sizes & 0x0F)
        offset += 1
        let baseAndIndex = data[offset]
        let baseSize = Int(baseAndIndex >> 4)
        let indexSize = version >= 1 ? Int(baseAndIndex & 0x0F) : 0
        offset += 1
        let count: Int
        if version < 2 { count = Int(be16(data, offset)); offset += 2 } else { count = Int(be32(data, offset)); offset += 4 }

        var result: [(Int, Int)] = []
        for _ in 0 ..< count {
            guard offset + 4 <= end else { break }
            let identifier: Int
            if version < 2 { identifier = Int(be16(data, offset)); offset += 2 } else { identifier = Int(be32(data, offset)); offset += 4 }
            var construction = 0
            if version >= 1 { construction = Int(be16(data, offset)) & 0x0FFF; offset += 2 }
            let dataReference = Int(be16(data, offset))
            offset += 2
            let base = readBE(data, offset, baseSize)
            offset += baseSize
            guard offset + 2 <= end else { break }
            let extentCount = Int(be16(data, offset))
            offset += 2
            for _ in 0 ..< extentCount {
                if version >= 1, indexSize > 0 { offset += indexSize }
                let extentOffset = readBE(data, offset, offsetSize)
                offset += offsetSize
                let extentLength = readBE(data, offset, lengthSize)
                offset += lengthSize
                guard offset <= end else { break }
                if wanted.contains(identifier), dataReference == 0, construction == 0 {
                    result.append((base + extentOffset, extentLength))
                }
            }
        }
        return result
    }

    /// Writes to a temporary neighbour, proves it still opens, then swaps it in.
    private static func replaceWithVerified(_ data: Data, to url: URL, format: String) throws {
        let staged = url.deletingLastPathComponent()
            .appendingPathComponent(".rc-clean-\(UUID().uuidString).\(url.pathExtension.lowercased())")
        defer { try? FileManager.default.removeItem(at: staged) }
        try data.write(to: staged)
        guard let source = CGImageSourceCreateWithURL(staged as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else {
            throw ScrubError(message: "Cleaning the \(format) metadata left a file that no longer opens, so nothing was kept.")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: staged)
    }

    // MARK: - Byte helpers

    private static func ascii(_ data: [UInt8], _ start: Int, _ length: Int) -> String {
        guard start >= 0, start + length <= data.count else { return "" }
        return String(decoding: data[start ..< start + length], as: UTF8.self)
    }

    private static func setASCII(_ data: inout [UInt8], _ start: Int, _ text: String) {
        let bytes = Array(text.utf8)
        guard start >= 0, start + bytes.count <= data.count else { return }
        for (index, byte) in bytes.enumerated() { data[start + index] = byte }
    }

    private static func le32(_ data: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset]) | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
    }

    private static func be32(_ data: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16
            | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
    }

    private static func be64(_ data: [UInt8], _ offset: Int) -> UInt64 {
        guard offset + 8 <= data.count else { return 0 }
        var value: UInt64 = 0
        for index in offset ..< offset + 8 { value = value << 8 | UInt64(data[index]) }
        return value
    }

    private static func be16(_ data: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
    }

    private static func readBE(_ data: [UInt8], _ offset: Int, _ size: Int) -> Int {
        guard size > 0, offset + size <= data.count else { return 0 }
        var value = 0
        for index in offset ..< offset + size { value = value << 8 | Int(data[index]) }
        return value
    }

    private static func skipCString(_ data: [UInt8], _ start: Int, _ end: Int) -> Int {
        var offset = start
        while offset < end, data[offset] != 0 { offset += 1 }
        return offset + 1
    }

    private static func readCString(_ data: [UInt8], _ start: Int, _ end: Int) -> String {
        var offset = start
        while offset < end, data[offset] != 0 { offset += 1 }
        return ascii(data, start, max(0, offset - start))
    }

    // MARK: - ImageIO route

    private static func rewriteImage(_ sourceURL: URL, metadata: CGImageMetadata,
                                     to output: URL) throws {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw ScrubError(message: "Could not re-read the converted picture.")
        }
        guard let type = UTType(filenameExtension: output.pathExtension)?.identifier,
              let destination = CGImageDestinationCreateWithURL(output as CFURL, type as CFString, 1, nil) else {
            throw ScrubError(message: "This picture format cannot be cleaned in place. Nothing was changed.")
        }
        // ImageIO treats the provided metadata as a filter over the source's own: tags named
        // here survive, everything else is dropped. CopyImageSource keeps the compressed pixels.
        let options: [String: Any] = [
            kCGImageDestinationMergeMetadata as String: false,
            kCGImageDestinationMetadata as String: metadata,
            kCGImageMetadataShouldExcludeGPS as String: true,
            kCGImageMetadataShouldExcludeXMP as String: true
        ]
        var failure: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &failure) else {
            let reason = failure?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw ScrubError(message: "Could not remove the picture's metadata: \(reason)")
        }
    }

    /// Drop every PNG chunk that can carry text, dates or EXIF. The pixels (IDAT), the palette
    /// and the colour profile (iCCP) are copied byte for byte.
    private static func stripPNGChunks(_ url: URL, to output: URL) throws {
        let data = try Data(contentsOf: url)
        guard data.count > 8, data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else {
            throw ScrubError(message: "This file is not a valid PNG, so its metadata was not touched.")
        }
        let dropped: Set<String> = ["eXIf", "iTXt", "tEXt", "zTXt", "tIME"]
        var out = Data(data.prefix(8))
        var offset = 8
        while offset + 12 <= data.count {
            let length = data[offset ..< offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let typeEnd = offset + 8
            guard typeEnd <= data.count, length >= 0, typeEnd + length + 4 <= data.count else { break }
            let type = String(decoding: data[offset + 4 ..< typeEnd], as: UTF8.self)
            if !dropped.contains(type) {
                out.append(data[offset ..< typeEnd + length + 4])
            }
            offset = typeEnd + length + 4
            if type == "IEND" { break }
        }
        try out.write(to: output)
    }

    private static func replacing(_ url: URL) -> URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(".privacy-\(UUID().uuidString).\(url.pathExtension)")
    }
}
