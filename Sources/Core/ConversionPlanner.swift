import Foundation

/// Works out which engine handles a renamed file — and says why when nobody can.
///
/// The target extension alone is not enough: the *source bytes* decide whether a `.pdf` is a
/// photo to wrap or a document to typeset, and whether a `.png` is a picture to convert or a
/// video frame to grab.
struct ConversionPlanner {
    struct Plan {
        let engine: String
        let run: (() throws -> EngineRun)?
        let reason: String?
    }

    /// A PDF (the source itself, or a document already typeset into a temporary PDF) ready
    /// to have chosen pages rendered at a chosen resolution.
    struct PageSource {
        let pdf: URL
        let pageCount: Int
        let pageWidth: Double
        let pageHeight: Double
        let setupRun: EngineRun
        let cleanup: [URL]
    }

    enum PageSourceResult {
        case ready(PageSource)
        case failed(EngineRun)
    }

    let resolver: BinaryResolver

    /// Know the page count and page size for a PDF or document becoming a picture —
    /// typesetting a document into a temporary PDF when it is not one already. The router
    /// calls this before asking "Which pages?" / resolution, and the conversion reuses the
    /// same prepared PDF so a document is typeset only once.
    func preparePages(source: URL, target: String, detected: String?) throws -> PageSourceResult? {
        guard ImageEngine.supported.contains(target) else { return nil }
        if detected == "pdf" {
            guard let info = PDFEngine.pageInfo(source) else {
                var run = EngineRun()
                run.exitCode = 1
                run.message = "This PDF could not be read."
                run.stderr = run.message ?? ""
                return .failed(run)
            }
            return .ready(PageSource(pdf: source, pageCount: info.count, pageWidth: info.width,
                                     pageHeight: info.height, setupRun: EngineRun(), cleanup: []))
        }
        if detected == "text" || detected == "zip" || detected == "ipynb" {
            guard let pandoc = resolver.path(for: .pandoc) else {
                return .failed(missingRun("Pandoc is not installed. Run: brew install pandoc"))
            }
            guard resolver.path(for: .magick) != nil else {
                return .failed(missingRun("ImageMagick is not installed. Run: brew install imagemagick"))
            }
            let rich = RichTextPDFEngine.canRender(source: source, detected: detected)
            let pdf = FileManager.default.temporaryDirectory
                .appendingPathComponent("rc-page-\(UUID().uuidString).pdf")
            let run = try PDFEngine.typesetDocument(source: source, pdf: pdf, pandoc: pandoc, useRich: rich)
            guard run.succeeded, let info = PDFEngine.pageInfo(pdf) else {
                try? FileManager.default.removeItem(at: pdf)
                if !run.succeeded { return .failed(run) }
                return .failed(failedRun("The document could not be laid out as a PDF."))
            }
            return .ready(PageSource(pdf: pdf, pageCount: info.count, pageWidth: info.width,
                                     pageHeight: info.height, setupRun: run, cleanup: [pdf]))
        }
        if detected == "doc" {
            guard resolver.path(for: .magick) != nil else {
                return .failed(missingRun("ImageMagick is not installed. Run: brew install imagemagick"))
            }
            let pdf = FileManager.default.temporaryDirectory
                .appendingPathComponent("rc-legacy-\(UUID().uuidString).pdf")
            let run = try LegacyDocEngine.typesetPDF(source: source, pdf: pdf)
            guard run.succeeded, let info = PDFEngine.pageInfo(pdf) else {
                try? FileManager.default.removeItem(at: pdf)
                if !run.succeeded { return .failed(run) }
                return .failed(failedRun("The Word document could not be laid out as a PDF."))
            }
            return .ready(PageSource(pdf: pdf, pageCount: info.count, pageWidth: info.width,
                                     pageHeight: info.height, setupRun: run, cleanup: [pdf]))
        }
        return nil
    }

    private func missingRun(_ message: String) -> EngineRun {
        failedRun(message)
    }

    private func failedRun(_ message: String) -> EngineRun {
        var run = EngineRun()
        run.exitCode = 1
        run.message = message
        run.stderr = message
        return run
    }

    /// Typeset (when needed) and render the chosen pages at `dpi`.
    private func picturePlan(engineLabel: String, source: URL, target: String, output: URL,
                             detected: String?, magick: String, modifiers: [String],
                             pages: [Int], dpi: Int, ready: PageSource?) -> Plan {
        Plan(engine: engineLabel, run: {
            var run: EngineRun
            var pageSource: PageSource
            var cleanup: [URL] = []
            if let ready {
                run = ready.setupRun
                pageSource = ready
            } else {
                guard let result = (try? self.preparePages(source: source, target: target, detected: detected)) ?? nil else {
                    return self.failedRun("This file could not be prepared for conversion.")
                }
                switch result {
                case .failed(let failure):
                    return failure
                case .ready(let prepared):
                    run = prepared.setupRun
                    pageSource = prepared
                    cleanup = prepared.cleanup
                }
            }
            defer { cleanup.forEach { try? FileManager.default.removeItem(at: $0) } }
            let rendered = try PDFEngine.pagesToImages(source: pageSource.pdf, target: target,
                                                       pages: pages, output: output, magick: magick,
                                                       modifiers: modifiers, dpi: dpi)
            run.merge(rendered)
            return run
        }, reason: nil)
    }

    func makePlan(source: URL, parsed: ParsedFilename, output: URL, detected: String?,
                  pages: [Int]? = nil, dpi: Int? = nil, prepared: PageSource? = nil) -> Plan {
        let target = parsed.targetExtension
        let isMedia = detected.map(MediaEngine.readable.contains) == true
        // A recording (or a video's soundtrack) becoming text is a transcription, not the
        // "sound cannot become a document" dead end.
        let transcribes = isMedia && SpeechEngine.textTargets.contains(target)

        // Pairs no engine can handle are refused in plain language, before any engine runs.
        if let why = FileSignature.refusal(source: source, detected: detected, target: target,
                                           stem: parsed.stem, hasOCR: parsed.has("ocr"),
                                           transcribes: transcribes) {
            return Plan(engine: "None", run: nil, reason: why)
        }

        // A plain-text file renamed to its own format with +privacy: there is no hidden property
        // to remove, and pretending otherwise would be worse than saying so.
        if parsed.has("privacy"), DocumentScrubber.textTargets.contains(target),
           source.pathExtension.lowercased() == target {
            return Plan(engine: "None", run: nil,
                        reason: "A .\(target) file has no hidden properties to remove — the text itself is the document. Nothing was changed.")
        }

        // A document renamed to its own format with +privacy is not a conversion at all: copy it
        // and remove the author, company and software fields in place.
        if parsed.has("privacy"), DocumentScrubber.supported.contains(target),
           DocumentScrubber.matches(detected: detected, extension: target),
           source.pathExtension.lowercased() == target {
            return Plan(engine: DocumentScrubber.displayName, run: {
                try FileManager.default.copyItem(at: source, to: output)
                var run = EngineRun()
                do {
                    try DocumentScrubber.scrub(output)
                } catch {
                    run.exitCode = 1
                    run.stderr = error.localizedDescription
                    run.message = error.localizedDescription
                }
                run.commands.append("privacy: remove document properties")
                return run
            }, reason: nil)
        }

        // A modifier the file cannot honour is a mistake, not a no-op. Refuse it by name.
        if let why = ModifierRules.refusal(parsed, detected: detected, target: target) {
            return Plan(engine: "None", run: nil, reason: why)
        }

        // Pandoc cannot read LaTeX, so a LaTeX file can only be written, never read. Say so
        // plainly instead of handing the bytes to Pandoc and reporting "exit code 43".
        if detected == "text", target != "tex", DocumentEngine.isLaTeX(source) {
            return Plan(engine: "None", run: nil,
                        reason: "A LaTeX file cannot be read by RenameConvert — Pandoc cannot read LaTeX. Rename it to .tex to keep it as it is, or convert it to .docx or .md in another app first.")
        }

        let isPhoto = detected.map(ImageEngine.readable.contains) == true
        let isVideo = detected.map { MediaEngine.videoTargets.contains($0) || MediaEngine.readableVideo.contains($0) } == true
        let isDocument = detected == "text" || detected == "zip" || detected == "ipynb"

        let chosenPages = (pages?.isEmpty == false) ? pages! : [1]
        let chosenDPI = dpi ?? PageSelection.defaultDPI

        // Text and documents become pictures: typeset to PDF, then render the chosen pages
        // (default: page 1) at the chosen resolution (default: 300 dpi).
        if ImageEngine.supported.contains(target), isDocument {
            guard resolver.path(for: .pandoc) != nil else { return missing(.pandoc)! }
            guard let magick = resolver.path(for: .magick) else { return missing(.magick)! }
            let rich = RichTextPDFEngine.canRender(source: source, detected: detected)
            let label = rich ? "\(RichTextPDFEngine.displayName) + \(ImageEngine.displayName)"
                             : "Pandoc + ImageMagick"
            return picturePlan(engineLabel: label, source: source, target: target, output: output,
                               detected: detected, magick: magick, modifiers: parsed.modifiers,
                               pages: chosenPages, dpi: chosenDPI, ready: prepared)
        }

        // Drawings go through librsvg, because ImageMagick's own SVG coder drops text.
        if detected == "svg", ImageEngine.supported.contains(target) || target == "pdf" {
            guard let magick = resolver.path(for: .magick) else { return missing(.magick)! }
            guard let rsvg = resolver.path(for: .rsvg) else {
                return Plan(engine: "None", run: nil,
                            reason: "Reading SVG needs librsvg: brew install librsvg")
            }
            return Plan(engine: "librsvg + \(ImageEngine.displayName)", run: {
                try ImageEngine.convertSVG(source: source, target: target, modifiers: parsed.modifiers,
                                           output: output, magick: magick, rsvg: rsvg)
            }, reason: nil)
        }

        // Legacy Word as a picture: textutil turns it into RTF, the macOS text engine prints
        // that as a PDF, and ImageMagick renders the chosen pages. This has to come before
        // the general picture branch, which would hand the .doc straight to ImageMagick.
        if detected == "doc", ImageEngine.supported.contains(target) {
            guard let magick = resolver.path(for: .magick) else { return missing(.magick)! }
            let label = "\(LegacyDocEngine.displayName) + \(RichTextPDFEngine.displayName) + \(ImageEngine.displayName)"
            return picturePlan(engineLabel: label, source: source, target: target, output: output,
                               detected: detected, magick: magick, modifiers: parsed.modifiers,
                               pages: chosenPages, dpi: chosenDPI, ready: prepared)
        }

        // PDF pages as pictures: chosen pages at the chosen resolution (plain renames and
        // headless calls default to the first page at 300 dpi; the dialog was shown before
        // this plan when a person was there to answer it).
        if ImageEngine.supported.contains(target), detected == "pdf" {
            guard let magick = resolver.path(for: .magick) else { return missing(.magick)! }
            return picturePlan(engineLabel: ImageEngine.displayName, source: source, target: target,
                               output: output, detected: detected, magick: magick,
                               modifiers: parsed.modifiers, pages: chosenPages, dpi: chosenDPI,
                               ready: prepared)
        }

        // Pictures: images become images (or a one-page PDF); a video gives up its first frame.
        if ImageEngine.supported.contains(target) || (target == "pdf" && isPhoto) {
            if isVideo, ImageEngine.supported.contains(target) {
                guard let ffmpeg = resolver.path(for: .ffmpeg) else { return missing(.ffmpeg)! }
                return Plan(engine: MediaEngine.displayName, run: {
                    if target == "gif" {
                        // A video renamed .gif should move, not become a single frame.
                        return try MediaEngine.convert(source: source, target: target,
                                                       modifiers: parsed.modifiers, output: output, ffmpeg: ffmpeg)
                    }
                    // WebP, HEIC and ICO have no FFmpeg muxer, so the frame is taken as a PNG
                    // and ImageMagick writes the picture.
                    let magick = resolver.path(for: .magick)
                    return try MediaEngine.stillFrame(source: source, target: target, output: output,
                                                      ffmpeg: ffmpeg, magick: magick)
                }, reason: nil)
            }
            guard let magick = resolver.path(for: .magick) else { return missing(.magick)! }
            if target == "pdf" {
                return Plan(engine: "\(ImageEngine.displayName) + \(PDFEngine.displayName)", run: {
                    try PDFEngine.pagesToPDF(source: source, target: target, output: output, magick: magick,
                                                sourceFormat: detected, modifiers: parsed.modifiers)
                }, reason: nil)
            }
            return Plan(engine: ImageEngine.displayName, run: {
                try ImageEngine.convert(source: source, target: target, modifiers: parsed.modifiers,
                                        output: output, magick: magick, sourceFormat: detected)
            }, reason: nil)
        }

        if VisionEngine.handles(parsed) {
            return Plan(engine: VisionEngine.displayName, run: {
                try VisionEngine.convert(source: source, target: target,
                                         modifiers: parsed.modifiers, output: output)
            }, reason: nil)
        }

        // Sound, or the soundtrack of a video, becomes text on this Mac only. A language
        // modifier (`+hindi`) overrides the Settings picker for this file alone.
        if transcribes {
            let locale = SpeechEngine.modifierLocale(in: parsed.modifiers)
            return Plan(engine: SpeechEngine.displayName, run: {
                try SpeechEngine.transcribe(source: source, output: output, locale: locale)
            }, reason: nil)
        }

        // Text read aloud: a .txt renamed to .mp3 is spoken by the synthesizer, not sent
        // to FFmpeg as if it were audio. Documents go through the same text extraction
        // the document engine uses; a language modifier picks the voice's language.
        if MediaEngine.audioTargets.contains(target),
           let detected, SpeechSynthesisEngine.canReadText(detected) {
            guard let ffmpeg = resolver.path(for: .ffmpeg) else { return missing(.ffmpeg)! }
            let pandoc = resolver.path(for: .pandoc)
            let locale = SpeechEngine.modifierLocale(in: parsed.modifiers)
            return Plan(engine: SpeechSynthesisEngine.displayName, run: {
                try SpeechSynthesisEngine.convert(source: source, target: target, modifiers: parsed.modifiers,
                                                  output: output, ffmpeg: ffmpeg, pandoc: pandoc, locale: locale)
            }, reason: nil)
        }

        // A rename inside the ISO-BMFF video family is a container change: copy the streams and
        // let the muxer write the brand the new name asks for. `+keep` may come along; any other
        // modifier asks for a re-encode, which the ordinary media branch handles.
        if let detected, MediaEngine.isoBMFFVideo.contains(detected),
           MediaEngine.isoBMFFVideo.contains(target), detected != target,
           parsed.modifiers.allSatisfy({ $0 == "keep" }) {
            guard let ffmpeg = resolver.path(for: .ffmpeg) else { return missing(.ffmpeg)! }
            return Plan(engine: "\(MediaEngine.displayName) (copy)", run: {
                try MediaEngine.remux(source: source, target: target, output: output, ffmpeg: ffmpeg)
            }, reason: nil)
        }

        if MediaEngine.supported.contains(target) {
            guard let ffmpeg = resolver.path(for: .ffmpeg) else { return missing(.ffmpeg)! }
            return Plan(engine: MediaEngine.displayName, run: {
                try MediaEngine.convert(source: source, target: target, modifiers: parsed.modifiers,
                                        output: output, ffmpeg: ffmpeg, sourceFormat: detected)
            }, reason: nil)
        }

        // Legacy Word: textutil first, then pandoc (or the macOS printer for PDF).
        if detected == "doc", DocumentEngine.supported.contains(target) {
            let label = target == "pdf"
                ? "\(LegacyDocEngine.displayName) + \(RichTextPDFEngine.displayName)"
                : "\(LegacyDocEngine.displayName) + \(DocumentEngine.displayName)"
            let pandoc = resolver.path(for: .pandoc)
            return Plan(engine: label, run: {
                try LegacyDocEngine.convert(source: source, target: target, output: output, pandoc: pandoc)
            }, reason: nil)
        }

        // Legacy Word: textutil first, then pandoc (or the macOS printer for PDF).
        if detected == "doc", DocumentEngine.supported.contains(target) {
            let label = target == "pdf"
                ? "\(LegacyDocEngine.displayName) + \(RichTextPDFEngine.displayName)"
                : "\(LegacyDocEngine.displayName) + \(DocumentEngine.displayName)"
            let pandoc = resolver.path(for: .pandoc)
            return Plan(engine: label, run: {
                try LegacyDocEngine.convert(source: source, target: target, output: output, pandoc: pandoc)
            }, reason: nil)
        }

        if DocumentEngine.supported.contains(target) {
            guard let pandoc = resolver.path(for: .pandoc) else { return missing(.pandoc)! }
            // Simple Word/ODT/RTF/HTML documents are printed by macOS itself, which keeps their
            // fonts, sizes and alignment; LaTeX would replace them with its own.
            if target == "pdf", !isPhoto, RichTextPDFEngine.canRender(source: source, detected: detected) {
                return Plan(engine: RichTextPDFEngine.displayName, run: {
                    try RichTextPDFEngine.convert(source: source, output: output)
                }, reason: nil)
            }
            let photo = isPhoto
            let pdfSource = detected == "pdf" && target != "pdf"
            let photoFormat = detected ?? "jpg"
            let plainText = DocumentEngine.plainTextTargets.contains(target)
            // No text layer means the pages are pictures; that is the only path that needs OCR.
            let scanned = pdfSource && PDFEngine.pdfText(source)
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if scanned, resolver.path(for: .magick) == nil {
                return Plan(engine: "None", run: nil,
                            reason: "This PDF is a scan with no text layer. Reading it needs ImageMagick: brew install imagemagick")
            }
            let label = scanned
                ? "\(PDFEngine.displayName) + \(VisionEngine.displayName) (OCR)"
                : (pdfSource ? (plainText ? PDFEngine.displayName : "\(PDFEngine.displayName) + \(DocumentEngine.displayName)") : DocumentEngine.displayName)
            return Plan(engine: label, run: {
                if photo {
                    return try DocumentEngine.embedImage(source: source, target: target, format: photoFormat,
                                                         output: output, pandoc: pandoc)
                }
                if pdfSource {
                    return try PDFEngine.fromPDF(source: source, target: target, output: output,
                                                 pandoc: pandoc, magick: resolver.path(for: .magick))
                }
                return try DocumentEngine.convert(source: source, target: target, modifiers: parsed.modifiers,
                                                  output: output, pandoc: pandoc)
            }, reason: nil)
        }

        let list = ConversionRouter.allFormats.sorted().joined(separator: ", ")
        return Plan(engine: "None", run: nil,
                    reason: "RenameConvert cannot produce .\(target) files yet. Supported: \(list).")
    }

    /// Ready-made "not installed" plan for an engine the pair needs.
    func missing(_ tool: ExternalTool) -> Plan? {
        guard resolver.path(for: tool) == nil else { return nil }
        return Plan(engine: tool.displayName, run: nil,
                    reason: "\(tool.displayName) is not installed. Run: brew install \(tool.brewFormula)")
    }
}
