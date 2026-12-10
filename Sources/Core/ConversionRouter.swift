import Foundation

/// Decides which engine handles a renamed file, runs it, and only then trashes the original.
final class ConversionRouter: @unchecked Sendable {
    /// Every extension this app can write, from all three engines.
    static let allFormats = ImageEngine.supported.union(MediaEngine.supported).union(DocumentEngine.supported)

    // MARK: - The formats a refusal message names
    //
    // These lists are built from the real sets the scrubbers and engines use, so the text in a
    // refusal cannot drift away from what the app actually supports. The long aliases (`.jpeg`,
    // `.tif`, `.htm`) are left out: the short form is the one people type.

    private static let formatAliases: Set<String> = ["jpeg", "tif", "htm"]

    private static func list(_ formats: Set<String>) -> String {
        formats.subtracting(formatAliases).sorted().map { ".\($0)" }.joined(separator: ", ")
    }

    static var pictureFormats: String { list(MetadataScrubber.supported) }
    static var documentFormats: String { list(DocumentScrubber.supported) }
    static var mediaFormats: String { list(MediaEngine.supported) }
    static var audioFormats: String { list(MediaEngine.audioTargets) }

    private let resolver: BinaryResolver
    private let planner: ConversionPlanner
    private let backup: BackupManager
    private let outputs: OutputGuard

    init(resolver: BinaryResolver, backup: BackupManager, outputs: OutputGuard) {
        self.resolver = resolver
        self.planner = ConversionPlanner(resolver: resolver)
        self.backup = backup
        self.outputs = outputs
    }

    // MARK: - Running

    func process(_ source: URL, keepOriginals: Bool = false,
                 extraModifiers: [String] = [], targetExtensionOverride: String? = nil,
                 cancellation: CancellationToken? = nil) -> ConversionOutcome {
        // Installed for the engines on this (serial) thread: CommandRunner and the speech
        // recogniser poll it, so a user cancellation stops work promptly. The checkpoints
        // below re-check it before the original is ever moved.
        let token = cancellation ?? CancellationToken()
        CancellationToken.installForCurrentThread(token)
        defer { CancellationToken.clearForCurrentThread() }

        guard var parsed = ParsedFilename.parse(source.lastPathComponent) else { return .ignored }
        if !extraModifiers.isEmpty { parsed = parsed.adding(extraModifiers) }
        // Presets are typing shortcuts: expand them before any rule looks at the modifiers.
        let expanded = PresetStore.expand(parsed.modifiers)
        if expanded != parsed.modifiers {
            parsed = ParsedFilename(originalName: parsed.originalName, stem: parsed.stem,
                                    modifiers: expanded, typedExtension: parsed.typedExtension,
                                    targetExtension: parsed.targetExtension)
        }
        // A caller that supplies its own modifiers may also dictate the target extension
        // (the Transcribe Finder service: the file keeps its name, the conversion writes
        // .txt). Without this the parsed target would stay the source's real extension.
        if let targetExtensionOverride {
            let typed = targetExtensionOverride.lowercased()
            parsed = ParsedFilename(originalName: parsed.originalName, stem: parsed.stem,
                                    modifiers: parsed.modifiers, typedExtension: typed,
                                    targetExtension: ParsedFilename.canonical(typed))
        }
        let folder = source.deletingLastPathComponent()
        let destination = folder.appendingPathComponent(parsed.destinationName)
        let target = parsed.targetExtension
        // A file that merely arrives carrying an extension this app cannot produce (a downloaded
        // `.json`, `.dmg`, `.pkg` …) is not a conversion request. Stay quiet instead of logging a
        // failure for every stray download; real mistakes still get their own explanations below.
        guard Self.allFormats.contains(target) else { return .ignored }
        let detected = FileSignature.detect(source)
        // A full disk is how converters lose originals. Check before writing anything.
        if let free = DiskSpace.freeBytes(at: folder) {
            let needed = DiskSpace.requiredBytes(for: source)
            if free < needed {
                return failure(source: source, destination: destination, engine: "None",
                               message: "Not enough free space to convert safely: about \(BackupManager.humanSize(needed)) needed, \(BackupManager.humanSize(free)) available. Nothing was changed.")
            }
        }

        // The real format, used for the Trash name and the "DOCX → PDF" label.
        let realFormat = DocumentEngine.contentExtension(source, detected: detected)

        // A 0-byte file has nothing to convert and no signature to read, so say that plainly
        // instead of letting the ignore rule below call it "already matching".
        if let size = (try? FileManager.default.attributesOfItem(atPath: source.path)[.size]) as? Int64,
           size == 0 {
            return failure(source: source, destination: destination, engine: "None",
                           message: "This file is empty (0 bytes). Nothing was changed.")
        }

        if destination.path != source.path, FileManager.default.fileExists(atPath: destination.path) {
            return failure(
                source: source, destination: destination, engine: "None",
                message: "\(destination.lastPathComponent) already exists. Nothing was changed — rename or remove the existing file first."
            )
        }
        // An ordinary rename: the bytes already match what the new name claims, so never re-encode.
        // The bytes decide — `scan.tiff` renamed `scan.pdf` carries the target extension but still
        // holds TIFF data, and must be converted.
        let sameExtension = source.pathExtension.lowercased() == target
        if !parsed.hasModifiers,
           FileSignature.alreadyMatches(source: source, detected: detected, target: target, extensionMatches: sameExtension) {
            // When the bytes could not be identified, "it already matches" is only a guess — and
            // the watcher only ever sees the new name. Stay quiet only for formats this app can
            // never write (a plain rename of notes.bin); anything else gets a real attempt, so a
            // file that is not what its extension claims fails loudly instead of being skipped.
            if detected != nil || !Self.allFormats.contains(target) { return .ignored }
        }

        // `note+pdf.docx` is a common mistake: the format belongs after the dot, not after a +.
        if let spelled = parsed.modifiers.first(where: { Self.allFormats.contains($0) && $0 != target }) {
            return failure(source: source, destination: destination, engine: "None",
                message: "“+\(spelled)” is a file format, not a modifier. Rename it to \(parsed.stem).\(spelled) — or \(parsed.stem)+keep.\(spelled) to keep the original too.")
        }

        // Privacy is a promise about the *result*: whatever is written must really be clean.
        // Pictures are cleaned by ImageIO, documents by `DocumentScrubber`; a result in neither
        // family is refused rather than labelled "privacy".
        if parsed.has("privacy") {
            // The extension the user typed is the one actually written: `.heif` canonicalises to
            // `heic` for comparisons, but ImageIO cannot re-open a `public.heif` destination, so
            // the scrub would fail after the picture had been encoded. Check what gets written.
            let written = parsed.typedExtension
            let cleanPicture = MetadataScrubber.supported.contains(written)
            let cleanDocument = DocumentScrubber.supported.contains(written)
            switch ModifierRules.kind(detected: detected) {
            case .picture:
                guard cleanPicture || cleanDocument else {
                    return failure(source: source, destination: destination, engine: "None",
                                   message: "A .\(written) file cannot keep a cleaned picture, so the GPS and camera details could remain. +privacy needs the result to be a picture (\(Self.pictureFormats)) or a document such as .pdf or .docx. Nothing was changed.")
                }
            case .document, .pdf:
                guard cleanDocument || cleanPicture || DocumentScrubber.textTargets.contains(written) else {
                    return failure(source: source, destination: destination, engine: "None",
                                   message: "A .\(written) file cannot be cleaned: its own properties would remain. +privacy works on \(Self.documentFormats) documents, on a picture result, or on plain text. Nothing was changed.")
                }
            case .video:
                // A video result is cleaned by copying the streams and dropping every tag;
                // a picture result (the first frame) is cleaned by the picture scrubber.
                guard MediaEngine.supported.contains(written) || ImageEngine.supported.contains(written) else {
                    return failure(source: source, destination: destination, engine: "None",
                                   message: "A .\(written) file cannot be cleaned: its own properties would remain. +privacy works on a video or audio file (\(Self.mediaFormats)), or on a picture result. Nothing was changed.")
                }
            case .audio:
                guard MediaEngine.audioTargets.contains(written) else {
                    return failure(source: source, destination: destination, engine: "None",
                                   message: "A .\(written) file cannot be cleaned: its own properties would remain. +privacy works on an audio file (\(Self.audioFormats)). Nothing was changed.")
                }
            default:
                break // An unknown file kind: the engines below decide.
            }
        }

        let temp = folder.appendingPathComponent(".renameconvert-\(UUID().uuidString).\(parsed.typedExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }

        let plan = planner.makePlan(source: source, parsed: parsed, output: temp, detected: detected)
        guard let run = plan.run else {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: plan.reason ?? "No converter is available for .\(target).")
        }

        let report: EngineRun
        do { report = try run() } catch {
            if token.isCancelled {
                return failure(source: source, destination: destination, engine: plan.engine,
                               message: "Cancelled. The original was not changed.")
            }
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "Could not start \(plan.engine): \(error.localizedDescription)")
        }
        let commands = report.commands.joined(separator: "\n")

        if token.isCancelled || report.cancelled {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "Cancelled. The original was not changed.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }
        if report.timedOut {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "\(plan.engine) took too long and was stopped.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }
        guard report.succeeded else {
            // A known missing helper beats "exit code 1": name it and say how to fix it.
            let hint = EngineHints.message(stderr: report.stderr, engine: plan.engine)
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: report.message ?? hint ?? "\(plan.engine) failed with exit code \(report.exitCode). The original is untouched.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }

        let validation = BackupManager.validate(url: temp, expecting: target)
        guard validation.ok else {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "\(plan.engine) reported success but \(validation.reason). The original is untouched.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }

        // A document was produced: remove the author, company, software and embedded-picture
        // details that the writing application put in. (Pictures were already cleaned by their
        // own engine; a same-format document scrub already happened in the plan above.)
        let written = parsed.typedExtension
        if parsed.has("privacy") {
            // Picture results are normally cleaned inside the image engine; a picture rendered
            // from a PDF or a document is not, so it is cleaned here as well.
            let scrubPicture = MetadataScrubber.supported.contains(written) && plan.engine != ImageEngine.displayName
            let scrubDocument = DocumentScrubber.supported.contains(written) && plan.engine != DocumentScrubber.displayName
            if scrubPicture || scrubDocument {
                do {
                    if scrubDocument { try DocumentScrubber.scrub(temp) } else { try MetadataScrubber.scrub(temp) }
                } catch {
                    return failure(source: source, destination: destination, engine: plan.engine,
                                   message: "The conversion worked but the metadata could not be removed, so nothing was changed: \(error.localizedDescription)",
                                   command: commands, exitCode: report.exitCode, stderr: report.stderr)
                }
                guard BackupManager.validate(url: temp, expecting: target).ok else {
                    return failure(source: source, destination: destination, engine: plan.engine,
                                   message: "The cleaned result is no longer a valid .\(written) file, so nothing was changed.",
                                   command: commands, exitCode: report.exitCode, stderr: report.stderr)
                }
            }
        }

        // Last checkpoint before the original is touched: a cancellation that landed while
        // the (already written) temp file was being scrubbed still changes nothing.
        if token.isCancelled {
            return failure(source: source, destination: destination, engine: plan.engine,
                           message: "Cancelled. The original was not changed.",
                           command: commands, exitCode: report.exitCode, stderr: report.stderr)
        }

        // The original keeps its real format. When that format differs from the converted one,
        // it also keeps its clean name (`report.docx` next to `report.pdf`); the `-original`
        // tag is only added when the two names would collide.
        let keep = keepOriginals || parsed.has("keep")
        let archiveName = keep
            ? backup.keptOriginalName(for: source, stem: parsed.stem, target: target, realFormat: realFormat)
            : BackupManager.originalName(stem: parsed.stem, extension: realFormat)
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
        if let note = report.note { message += " · \(note)" }
        if let trashURL { message += " · original in Trash as \(trashURL.lastPathComponent)" }
        else { message += " · original kept as \(keptURL.lastPathComponent)" }

        let undo = BackupManager.TrashEntry(
            originalURL: trashURL == nil ? keptURL : source, trashURL: trashURL, outputURL: destination)
        let record = ConversionRecord.make(
            source: source, destination: destination, engine: plan.engine, status: .success,
            message: message, command: commands, exitCode: report.exitCode,
            stderr: report.stderr.isEmpty ? nil : report.stderr, bytes: bytes, undo: undo
        )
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
