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

    /// Formats this can clean. AVIF is absent because macOS refuses lossless metadata
    /// modification for it ("image type 'public.avif' is not supported"), WebP because
    /// ImageIO can read it but not write it. Both are refused before any work is done.
    static let supported: Set<String> = ["jpg", "jpeg", "png", "tiff", "tif", "heic", "heif"]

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
