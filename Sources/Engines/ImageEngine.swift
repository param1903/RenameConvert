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
        "jpg", "png", "webp", "heic", "tiff", "gif", "bmp", "avif", "ico"
    ]

    /// What can be *read*. SVG is here because a drawing can become a picture, but it is
    /// deliberately absent from `supported`: this app never writes SVG back.
    static let readable: Set<String> = supported.union(["svg", "psd"])

    static func command(
        source: URL,
        target: String,
        modifiers: [String],
        output: URL,
        magick: String,
        sourceFormat: String? = nil
    ) -> CommandInvocation {
        var arguments: [String] = [inputArgument(source: source, detected: sourceFormat), "-auto-orient"]
        if sourceFormat == "psd" { arguments.append("-flatten") }

        if let resize = resizeArgument(modifiers: modifiers) {
            arguments += ["-resize", resize]
        }
        if target == "ico" {
            // An icon is never larger than 256 px; large sources are scaled down, never up.
            arguments += ["-resize", "256x256>"]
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

    static func convert(source: URL, target: String, modifiers: [String], output: URL, magick: String,
                        sourceFormat: String? = nil) throws -> EngineRun {
        let invocation = command(source: source, target: target, modifiers: modifiers, output: output,
                                 magick: magick, sourceFormat: sourceFormat)
        var run = EngineRun()
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

    /// SVG is drawn by librsvg first (ImageMagick's own SVG coder cannot handle text),
    /// then the ordinary image pipeline takes over. A PDF goes through the page renderer.
    static func convertSVG(source: URL, target: String, modifiers: [String], output: URL,
                           magick: String, rsvg: String) throws -> EngineRun {
        var run = EngineRun()
        let png = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-svg-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: png) }

        let render = CommandInvocation(executable: rsvg, arguments: ["-o", png.path, source.path])
        run.commands.append(render.shellCommand)
        run.absorb(try CommandRunner.run(render))
        guard run.exitCode == 0 else { return run }

        if target == "pdf" {
            let merged = try PDFEngine.pagesToPDF(source: png, target: "pdf", output: output, magick: magick)
            run.commands += merged.commands
            run.exitCode = merged.exitCode
            if !merged.stderr.isEmpty { run.stderr += merged.stderr }
            return run
        }

        let convert = command(source: png, target: target, modifiers: modifiers, output: output, magick: magick)
        run.commands.append(convert.shellCommand)
        run.absorb(try CommandRunner.run(convert))
        return run
    }

    /// ImageMagick trusts the extension first for some coders, so a file renamed to the wrong
    /// one (`favicon.ico` renamed `.png`) is refused outright. Tell it the real format when the
    /// bytes are ambiguous; `[0]` still means "first frame only".
    static func inputArgument(source: URL, detected: String?, firstFrame: Bool = true) -> String {
        let single = firstFrame ? "[0]" : ""
        guard let detected else { return "\(source.path)\(single)" }
        // PSD is multi-frame (one frame per layer) and rejects `[0]`; flattening is the cure.
        if detected == "psd" { return "psd:\(source.path)" }
        if ["ico", "svg"].contains(detected) { return "\(detected):\(source.path)[0]" }
        return "\(source.path)\(single)"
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
        case "ico": return "ICO"
        default: return target.uppercased()
        }
    }
}
