import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Text extraction with Apple's Vision framework (in-process, no extra binary).
/// Triggered by an `ocr` modifier on a text target, e.g. `scan+ocr.txt`.
struct VisionEngine {
    static let displayName = "Apple Vision"
    static let textTargets: Set<String> = ["txt", "md"]

    static func handles(_ parsed: ParsedFilename) -> Bool {
        parsed.has("ocr") && textTargets.contains(parsed.targetExtension)
    }

    static func convert(source: URL, target: String, modifiers: [String], output: URL) throws -> EngineRun {
        var run = EngineRun()
        run.commands.append("AppleVision VNRecognizeTextRequest: \(source.lastPathComponent) → \(output.lastPathComponent)")

        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            run.exitCode = 1
            run.stderr = "Could not read \(source.lastPathComponent) as an image."
            return run
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            run.exitCode = 1
            run.stderr = "Vision OCR failed: \(error.localizedDescription)"
            return run
        }

        let observations = (request.results ?? []).sorted { left, right in
            if abs(left.boundingBox.midY - right.boundingBox.midY) > 0.02 {
                return left.boundingBox.midY > right.boundingBox.midY
            }
            return left.boundingBox.minX < right.boundingBox.minX
        }
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }

        guard !lines.isEmpty else {
            run.exitCode = 1
            run.stderr = "No readable text was found in \(source.lastPathComponent)."
            return run
        }

        do {
            try (lines.joined(separator: "\n") + "\n").write(to: output, atomically: true, encoding: .utf8)
        } catch {
            run.exitCode = 1
            run.stderr = "Could not write the text file: \(error.localizedDescription)"
        }
        return run
    }
}
