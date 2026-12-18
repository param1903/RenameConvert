import Foundation
import PDFKit

enum PageParseResult {
    case pages([Int])
    case error(String)
}

enum PageRangesResult {
    case ranges([ClosedRange<Int>])
    case error(String)
}

/// What the "Which pages?" dialog decided: which pages, at what resolution, and whether
/// the original file stays beside the pictures for this conversion (off keeps the usual
/// Trash behaviour even when neither `+keep` nor the Settings option is on).
struct ChosenPages {
    let pages: [Int]
    let dpi: Int
    let keepOriginal: Bool
}

/// Everything the dialog needs to know about the source before a picture is rendered.
struct PagePromptInfo {
    let source: URL
    let stem: String
    let pageCount: Int
    let pageWidth: Double
    let pageHeight: Double
    let typedExtension: String
    let targetExtension: String
    let realExtension: String
    let isPDF: Bool
    /// Non-nil when keeping is already decided (`+keep` or the Settings option) — the
    /// dialog shows the checkbox ticked and locked, with this sentence as the reason.
    let keepFixed: String?
}

/// Page numbers a user asked for ("8–15, 20"), resolved against a real PDF/document,
/// plus the resolution presets and a rough final-size estimate ("≈ 1 MB per page").
/// Pure parsing/formatting, so the dialog, the rename prompt and `--to --pages` share
/// one definition of what was typed.
enum PageSelection {
    static let dpiOptions = [72, 150, 200, 300, 600]
    static let defaultDPI = 300
    static let minimumDPI = 36
    static let maximumDPI = 1200

    static func pageCount(of url: URL) -> Int { PDFDocument(url: url)?.pageCount ?? 0 }

    /// Syntax only: ranges with their endpoints as typed, range direction normalised,
    /// no knowledge of how many pages the document has yet.
    static func parseRanges(_ text: String) -> PageRangesResult {
        let typeLike = "Type pages like 8, 15 or 8–15."
        let cleaned = text
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
        let tokens = cleaned
            .components(separatedBy: CharacterSet(charactersIn: ",; \t"))
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else {
            return .error("Type at least one page number, like 8, 15 or 8–15.")
        }

        var ranges: [ClosedRange<Int>] = []
        for token in tokens {
            let parts = token.components(separatedBy: "-")
            if parts.count == 1 {
                guard let page = Int(parts[0]), (1 ... 10_000).contains(page) else {
                    return .error(typeLike)
                }
                ranges.append(page ... page)
            } else if parts.count == 2, let lo = Int(parts[0]), let hi = Int(parts[1]),
                      (1 ... 10_000).contains(lo), (1 ... 10_000).contains(hi) {
                ranges.append(min(lo, hi) ... max(lo, hi))
            } else {
                return .error(typeLike)
            }
        }
        return .ranges(ranges)
    }

    /// Turn ranges into a sorted page list, checking them against this document.
    static func resolve(_ ranges: [ClosedRange<Int>], pageCount: Int, noun: String = "PDF") -> PageParseResult {
        func outOfRange(_ page: Int) -> String {
            "Page \(page) doesn’t exist — this \(noun) has \(pageCount) pages."
        }
        var pages = Set<Int>()
        for range in ranges {
            guard range.lowerBound <= pageCount else { return .error(outOfRange(range.lowerBound)) }
            guard range.upperBound <= pageCount else { return .error(outOfRange(range.upperBound)) }
            pages.formUnion(range)
        }
        guard !pages.isEmpty else {
            return .error("Type at least one page number, like 8, 15 or 8–15.")
        }
        return .pages(pages.sorted())
    }

    static func parse(_ text: String, pageCount: Int, noun: String = "PDF") -> PageParseResult {
        switch parseRanges(text) {
        case .error(let message):
            return .error(message)
        case .ranges(let ranges):
            return resolve(ranges, pageCount: pageCount, noun: noun)
        }
    }

    /// "page-08.jpg" — width follows the document size (at least two digits), so names always sort.
    static func pageName(_ page: Int, pageCount: Int, ext: String) -> String {
        let width = max(2, String(pageCount).count)
        return String(format: "page-%0\(width)d.%@", page, ext)
    }

    /// "page-08.jpg … page-15.jpg and page-20.jpg" — runs of consecutive pages as one span.
    static func describe(_ pages: [Int], pageCount: Int, ext: String) -> String {
        let sorted = pages.sorted()
        var runs: [String] = []
        var start = 0
        while start < sorted.count {
            var end = start
            while end + 1 < sorted.count, sorted[end + 1] == sorted[end] + 1 { end += 1 }
            if end == start {
                runs.append(pageName(sorted[start], pageCount: pageCount, ext: ext))
            } else {
                runs.append("\(pageName(sorted[start], pageCount: pageCount, ext: ext)) … "
                    + pageName(sorted[end], pageCount: pageCount, ext: ext))
            }
            start = end + 1
        }
        guard runs.count > 1 else { return runs.first ?? "" }
        return runs.dropLast().joined(separator: ", ") + " and " + (runs.last ?? "")
    }

    // MARK: - Resolution and size estimate

    static func pixelSize(pageWidth: Double, pageHeight: Double, dpi: Int, target: String) -> (width: Int, height: Int) {
        let safeWidth = pageWidth > 0 ? pageWidth : 595.2
        let safeHeight = pageHeight > 0 ? pageHeight : 841.8
        let scale = Double(dpi) / 72.0
        var width = max(1, Int((safeWidth * scale).rounded()))
        var height = max(1, Int((safeHeight * scale).rounded()))
        if target == "ico" {
            // ImageMagick's icon writer refuses anything larger than 256 px.
            let cap = 256.0
            let fit = min(cap / Double(width), cap / Double(height), 1.0)
            if fit < 1.0 {
                width = max(1, Int(Double(width) * fit))
                height = max(1, Int(Double(height) * fit))
            }
        }
        return (width, height)
    }

    /// Rough bytes per pixel, measured on a 300 dpi A4 text page and rounded up a little.
    /// Only ever shown as "approx." — photos and scans come out larger than text.
    static func bytesPerPixel(for target: String) -> Double {
        switch target {
        case "jpg", "jpeg": return 0.12
        case "webp": return 0.08
        case "heic": return 0.10
        case "avif": return 0.05
        case "png": return 0.06
        case "gif": return 0.05
        case "tiff", "tif", "bmp": return 4.0
        case "ico": return 4.0
        default: return 0.12
        }
    }

    static func estimatedBytes(pageWidth: Double, pageHeight: Double, dpi: Int,
                               target: String, pages: Int) -> Int64 {
        let pixel = pixelSize(pageWidth: pageWidth, pageHeight: pageHeight, dpi: dpi, target: target)
        let perPage = Double(pixel.width) * Double(pixel.height) * bytesPerPixel(for: target)
        return Int64((perPage * Double(max(pages, 1))).rounded())
    }

    static func humanBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(bytes, 1))
    }
}
