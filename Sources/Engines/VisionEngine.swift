import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Text extraction with Apple's Vision framework (in-process, no extra binary).
/// Triggered by an `ocr` modifier on a text target, e.g. `scan+ocr.txt`.
struct VisionEngine {
    static let displayName = "Apple Vision"
    /// The formats the recognised text can be written into. `.markdown` is the same format as
    /// `.md` — it has to be here too, or `scan+ocr.markdown` would be refused while
    /// `scan+ocr.md` works. The list itself lives in `DocumentEngine.plainTextTargets`, so the
    /// OCR rule, the transcription rule and the refusal cannot drift apart.
    static let textTargets: Set<String> = DocumentEngine.plainTextTargets

    static func handles(_ parsed: ParsedFilename) -> Bool {
        parsed.has("ocr") && textTargets.contains(parsed.targetExtension)
    }

    /// Text recognised in one image, in reading order. Throws with a plain-language reason
    /// when the image cannot be read. Used by `convert` and by scanned-PDF OCR.
    static func recognise(_ url: URL) throws -> String {
        guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw OCRError("Could not read \(url.lastPathComponent) as an image.")
        }

        if CancellationToken.currentForThread?.isCancelled == true {
            throw OCRError("Cancelled. The original was not changed.")
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            throw OCRError("Vision OCR failed: \(error.localizedDescription)")
        }
        if CancellationToken.currentForThread?.isCancelled == true {
            throw OCRError("Cancelled. The original was not changed.")
        }

        let observations = (request.results ?? []).sorted { left, right in
            if abs(left.boundingBox.midY - right.boundingBox.midY) > 0.02 {
                return left.boundingBox.midY > right.boundingBox.midY
            }
            return left.boundingBox.minX < right.boundingBox.minX
        }
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        guard !lines.isEmpty else {
            throw OCRError("No readable text was found in \(url.lastPathComponent).")
        }
        return lines.joined(separator: "\n")
    }

    static func convert(source: URL, target: String, modifiers: [String], output: URL) throws -> EngineRun {
        var run = EngineRun()
        run.commands.append("AppleVision VNRecognizeTextRequest: \(source.lastPathComponent) → \(output.lastPathComponent)")

        let text: String
        do {
            text = try recognise(source)
        } catch {
            run.exitCode = 1
            // The row must say what went wrong in plain words, not "exit code 1". The reason
            // goes in `message` (the row) and in `stderr` (the error log).
            run.message = error.localizedDescription
            run.stderr = error.localizedDescription
            return run
        }

        do {
            try (text + "\n").write(to: output, atomically: true, encoding: .utf8)
        } catch {
            run.exitCode = 1
            run.message = "Could not write the text file: \(error.localizedDescription)"
            run.stderr = run.message ?? ""
        }
        return run
    }
}

struct OCRError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

