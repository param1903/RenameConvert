import Foundation

/// Decides which engine handles a renamed file, runs it, and only then trashes the original.
final class ConversionRouter: @unchecked Sendable {
    /// What will happen for one file. `run` is nil when the conversion is impossible.
    struct Plan {
        let engine: String
        let run: (() throws -> EngineRun)?
        let reason: String?
    }

    /// Every extension this app can write, from all three engines.
    static let allFormats = ImageEngine.supported.union(MediaEngine.supported).union(DocumentEngine.supported)

    private let resolver: BinaryResolver
    private let backup: BackupManager
    private let outputs: OutputGuard

    init(resolver: BinaryResolver, backup: BackupManager, outputs: OutputGuard) {
        self.resolver = resolver
        self.backup = backup
        self.outputs = outputs
    }

    // MARK: - Planning

    func makePlan(source: URL, parsed: ParsedFilename, output: URL, detected: String?) -> Plan {
        let target = parsed.targetExtension

        // Image targets — plus photo → PDF, which is a one-page PDF from ImageMagick.
        // Pandoc only understands documents, so an image never reaches it.
        let isImageJob = ImageEngine.supported.contains(target)
            || (target == "pdf" && detected.map(ImageEngine.supported.contains) == true)
        if isImageJob {
            if let missing = resolver.missingPlan(.magick) { return missing }
            let magick = resolver.path(for: .magick)!
            return Plan(engine: ImageEngine.displayName, run: {
                try ImageEngine.convert(source: source, target: target, modifiers: parsed.modifiers,
                                        output: output, magick: magick)
            }, reason: nil)
        }

        if VisionEngine.handles(parsed) {
            return Plan(engine: VisionEngine.displayName, run: {
                try VisionEngine.convert(source: source, target: target,
                                         modifiers: parsed.modifiers, output: output)
            }, reason: nil)
        }

        if target == "txt", let detected, ImageEngine.supported.contains(detected), !parsed.has("ocr") {
            return Plan(engine: "None", run: nil, reason: "To read text out of an image, rename it to \(parsed.stem)+ocr.txt")
        }

        // A photo cannot become a Word/RTF/HTML file; say so instead of failing inside Pandoc.
        if let detected, ImageEngine.supported.contains(detected), DocumentEngine.supported.contains(target) {
            return Plan(engine: "None", run: nil, reason: "A photo cannot become a .\(target) file. Use .pdf for a one-page PDF.")
        }

        if MediaEngine.supported.contains(target) {
            if let missing = resolver.missingPlan(.ffmpeg) { return missing }
            let ffmpeg = resolver.path(for: .ffmpeg)!
            return Plan(engine: MediaEngine.displayName, run: {
                try MediaEngine.convert(source: source, target: target, modifiers: parsed.modifiers,
                                        output: output, ffmpeg: ffmpeg)
            }, reason: nil)
        }

        if DocumentEngine.supported.contains(target) {
            if let missing = resolver.missingPlan(.pandoc) { return missing }
            let pandoc = resolver.path(for: .pandoc)!
            return Plan(engine: DocumentEngine.displayName, run: {
                try DocumentEngine.convert(source: source, target: target, modifiers: parsed.modifiers,
                                           output: output, pandoc: pandoc)
            }, reason: nil)
        }

        return Plan(engine: "None", run: nil,
                    reason: "RenameConvert cannot produce .\(target) files yet. Supported: \(Self.allFormats.sorted().joined(separator: ", ")).")
    }

    // MARK: - Running

    func process(_ source: URL, keepOriginals: Bool = false) -> ConversionOutcome {
        guard let parsed = ParsedFilename.parse(source.lastPathComponent) else { return .ignored }
        let folder = source.deletingLastPathComponent()
        let destination = folder.appendingPathComponent(parsed.destinationName)
        let target = parsed.targetExtension
        let detected = FileSignature.detect(source)
        // The real format, used for the Trash name and the "DOCX → PDF" label.
        let realFormat = DocumentEngine.contentExtension(source, detected: detected)

        if destination.path != source.path, FileManager.default.fileExists(atPath: destination.path) {
            return failure(
                source: source, destination: destination, engine: "None",
                message: "\(destination.lastPathComponent) already exists. Nothing was changed — rename or remove the existing file first."
            )
        }
        // An ordinary rename: the file already is what the name claims.
        if detected == target && !parsed.hasModifiers { return .ignored }

        // `note+pdf.docx` is a common mistake: the format belongs after the dot, not after a +.
        if let spelled = parsed.modifiers.first(where: { Self.allFormats.contains($0) && $0 != target }) {
            return failure(source: source, destination: destination, engine: "None",
                message: "“+\(spelled)” is a file format, not a modifier. Rename it to \(parsed.stem).\(spelled) — or \(parsed.stem)+keep.\(spelled) to keep the original too.")
        }

        let temp = folder.appendingPathComponent(".renameconvert-\(UUID().uuidString).\(parsed.typedExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }

        let plan = makePlan(source: source, parsed: parsed, output: temp, detected: detected)
        guard let run = plan.run else {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: plan.reason ?? "No converter is available for .\(target).")
        }

        let report: EngineRun
        do { report = try run() } catch {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "Could not start \(plan.engine): \(error.localizedDescription)")
        }
        let commands = report.commands.joined(separator: "\n")

        if report.timedOut {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "\(plan.engine) took too long and was stopped.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }
        guard report.succeeded else {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "\(plan.engine) failed with exit code \(report.exitCode). The original is untouched.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }

        let validation = BackupManager.validate(url: temp)
        guard validation.ok else {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "\(plan.engine) reported success but \(validation.reason). The original is untouched.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }

        // The original is renamed to `<stem>-original.<real format>` so it never looks like the
        // converted file. It is then moved to the Trash — unless the user asked to keep it.
        let keep = keepOriginals || parsed.has("keep")
        let archiveName = BackupManager.originalName(stem: parsed.stem, extension: realFormat)
        var trashURL: URL?
        var keptURL = source
        do {
            if keep {
                keptURL = try backup.rename(source, to: archiveName)
            } else {
                trashURL = try backup.trash(source, preferredName: archiveName)
            }
        } catch {
            let action = keep ? "renamed" : "moved to the Trash"
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "The conversion worked but the original could not be \(action), so nothing was changed: \(error.localizedDescription)",
                           command: commands, exitCode: report.exitCode)
        }

        do {
            try FileManager.default.moveItem(at: temp, to: destination)
        } catch {
            if let trashURL {
                try? FileManager.default.moveItem(at: trashURL, to: source)
            } else {
                try? FileManager.default.moveItem(at: keptURL, to: source)
            }
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "The converted file could not be put in place. The original was restored from the Trash: \(error.localizedDescription)",
                           command: commands, exitCode: report.exitCode)
        }

        outputs.mark(destination)
        let bytes = BackupManager.fileSize(destination)
        let fromLabel = realFormat.uppercased()
        var message = "\(fromLabel) → \(parsed.typedExtension.uppercased()) · \(BackupManager.humanSize(bytes))"
        if parsed.hasModifiers { message += " · \(parsed.modifierSummary)" }
        if let trashURL { message += " · original in Trash as \(trashURL.lastPathComponent)" }
        else { message += " · original kept as \(keptURL.lastPathComponent)" }

        let record = ConversionRecord.make(
            source: source, destination: destination, engine: plan.engine, status: .success,
            message: message, command: commands, exitCode: report.exitCode,
            stderr: report.stderr.isEmpty ? nil : report.stderr, bytes: bytes
        )
        let undo = BackupManager.TrashEntry(
            originalURL: trashURL == nil ? keptURL : source, trashURL: trashURL, outputURL: destination)
        return ConversionOutcome(record: record, undo: undo)
    }

    private func failure(
        source: URL, destination: URL?, engine: String, message: String,
        command: String? = nil, exitCode: Int32? = nil, stderr: String? = nil
    ) -> ConversionOutcome {
        ConversionOutcome(record: .make(
            source: source, destination: destination, engine: engine, status: .failed,
            message: message, command: command, exitCode: exitCode, stderr: stderr), undo: nil)
    }
}
