import Foundation

/// Still-image conversions through ImageMagick 7 (`magick`).
///
/// Safety details baked in:
/// - `source[0]` converts the first frame only (HEIC bursts, animated GIF, multi-page TIFF).
///   Image → PDF goes through `PDFEngine.pagesToPDF`, which keeps every page.
/// - `-auto-orient` bakes EXIF rotation into the pixels, so photos never arrive sideways.
/// - a colour profile is preserved unless the user asks for `min`.
struct ImageEngine {
    static let displayName = "ImageMagick"

    static let supported: Set<String> = [
        "jpg", "png", "webp", "heic", "tiff", "gif", "bmp", "avif"
    ]

    static func command(
        source: URL,
        target: String,
        modifiers: [String],
        output: URL,
        magick: String
    ) -> CommandInvocation {
        var arguments: [String] = ["\(source.path)[0]", "-auto-orient"]

        if let resize = resizeArgument(modifiers: modifiers) {
            arguments += ["-resize", resize]
        }
        if let quality = quality(target: target, modifiers: modifiers) {
            arguments += ["-quality", String(quality)]
        }
        if modifiers.contains("min") {
            arguments += ["-strip"]
            if target == "png" {
                arguments += [
                    "-define", "png:compression-level=9",
                    "-define", "png:compression-filter=5"
                ]
            }
            if target == "webp" {
                arguments += ["-define", "webp:method=6"]
            }
        }

        arguments.append("\(formatToken(for: target)):\(output.path)")
        return CommandInvocation(executable: magick, arguments: arguments)
    }

    static func convert(source: URL, target: String, modifiers: [String], output: URL, magick: String) throws -> EngineRun {
        let invocation = command(source: source, target: target, modifiers: modifiers, output: output, magick: magick)
        var run = EngineRun()
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

    /// `+1200px` fits the longest side to 1200 px and never enlarges; `+50%` scales both sides.
    /// Resizing happens before quality/`min` processing so compression applies to the result.
    static func resizeArgument(modifiers: [String]) -> String? {
        for modifier in modifiers {
            if modifier.hasSuffix("px"),
               let value = Int(modifier.dropLast(2)), value > 0 {
                return "\(value)x\(value)>"
            }
            if modifier.hasSuffix("%"),
               let value = Int(modifier.dropLast()), value > 0, value <= 400 {
                return "\(value)%"
            }
        }
        return nil
    }

    static func quality(target: String, modifiers: [String]) -> Int? {
        if modifiers.contains("min") { return target == "png" ? nil : 78 }
        for modifier in modifiers where modifier.count <= 3 {
            if let value = Int(modifier), (1...100).contains(value) { return value }
        }
        switch target {
        case "jpg", "webp", "heic", "avif": return 92
        default: return nil
        }
    }

    static func formatToken(for target: String) -> String {
        switch target {
        case "jpg": return "JPEG"
        case "png": return "PNG"
        case "webp": return "WEBP"
        case "heic": return "HEIC"
        case "tiff": return "TIFF"
        case "gif": return "GIF"
        case "bmp": return "BMP"
        case "avif": return "AVIF"
        default: return target.uppercased()
        }
    }
}
