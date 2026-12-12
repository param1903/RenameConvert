import AVFoundation
import Foundation

/// Text to speech with Apple's speech synthesizer: a text file (or document) renamed
/// to an audio extension is read aloud. Voices already installed on this Mac are used
/// as-is — nothing is downloaded by the app, and a language with no installed voice is
/// refused by name rather than spoken in the wrong language. Synthesis itself runs
/// through the bundled `say` command (the AVSpeechSynthesizer write API starves without
/// a pumped main runloop in CLI processes — measured 2026-12-10); AVSpeech is used only
/// to *choose* among installed voices. Compressed targets are encoded from the say
/// AIFF with FFmpeg, like every other audio conversion.
enum SpeechSynthesisEngine {
    static let displayName = "Apple Speech Synthesis"

    struct SynthesisError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Whether this engine can read the source kind at all (used by FileSignature's
    /// refusal gate and by the planner): plain text and readable documents yes,
    /// spreadsheets/decks/archives no (their own refusals still apply downstream).
    static func canReadText(_ detected: String?) -> Bool {
        guard let detected else { return false }
        return ["text", "zip", "ipynb", "doc", "pdf"].contains(detected)
    }

    /// Installed voices grouped by language — the `--voices` QA surface, and the pool
    /// `voice(for:)` picks from. Only voices already on this Mac appear.
    static func installedLanguages() -> [String] {
        Array(Set(AVSpeechSynthesisVoice.speechVoices().map(\.language))).sorted()
    }

    static func convert(source: URL, target: String, modifiers: [String], output: URL,
                        ffmpeg: String, pandoc: String?, locale: Locale?) throws -> EngineRun {
        let detected = FileSignature.detect(source)
        let text = try spokenText(source: source, detected: detected, pandoc: pandoc)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SynthesisError(message: "No readable text was found in \(source.lastPathComponent). Nothing was written.")
        }

        let wanted = locale ?? scriptLocale(in: trimmed) ?? Locale.current
        guard let voice = voice(for: wanted) else {
            throw SynthesisError(message: "No voice for \(wanted.identifier) is installed on this Mac, and a voice is never fetched in the background. Download one in System Settings → Accessibility → Spoken Content → System Voice, or rename without the language modifier. Nothing was changed.")
        }

        var run = EngineRun()
        run.commands.append("speech-synthesis: Apple Speech voice \(voice.name) (\(voice.language))")

        let textFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-tts-text-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: textFile) }
        try trimmed.write(to: textFile, atomically: true, encoding: .utf8)

        let spoken = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-tts-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: spoken) }
        let say = CommandInvocation(executable: "/usr/bin/say", arguments: [
            "-v", voice.name, "-o", spoken.path, "-f", textFile.path
        ])
        run.commands.append(say.shellCommand)
        run.absorb(try CommandRunner.run(say))
        guard run.succeeded else {
            if run.message == nil, !run.stderr.isEmpty { run.message = run.stderr }
            return run
        }

        if target == "aiff" {
            try FileManager.default.moveItem(at: spoken, to: output)
            return run
        }

        let bitrate = requestedBitrate(modifiers)
        let rate = { (fallback: Int) -> String in bitrate.map { "\($0)k" } ?? "\(fallback)k" }
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i", spoken.path]
        switch target {
        case "mp3": args += ["-c:a", "libmp3lame", "-b:a", rate(192)]
        case "m4a", "aac": args += ["-c:a", "aac", "-b:a", rate(192)]
        case "wav": args += ["-c:a", "pcm_s16le"]
        case "flac": args += ["-c:a", "flac"]
        case "ogg", "opus": args += ["-c:a", "libopus", "-b:a", rate(128), "-f", "ogg"]
        default: args += ["-c:a", "pcm_s16le"]
        }
        args.append(output.path)
        let invocation = CommandInvocation(executable: ffmpeg, arguments: args)
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

    // MARK: - Text extraction

    private static func spokenText(source: URL, detected: String?, pandoc: String?) throws -> String {
        let realFormat = DocumentEngine.contentExtension(source, detected: detected)
        if realFormat == "txt" {
            return (try? String(contentsOf: source, encoding: .utf8))
                ?? String(decoding: (try? Data(contentsOf: source)) ?? Data(), as: UTF8.self)
        }
        guard let pandoc else {
            throw SynthesisError(message: "Reading this file needs Pandoc: brew install pandoc")
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-tts-text-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: temp) }
        let run: EngineRun
        if detected == "pdf" {
            run = try PDFEngine.fromPDF(source: source, target: "txt", output: temp, pandoc: pandoc, magick: nil)
        } else if detected == "doc" {
            run = try LegacyDocEngine.convert(source: source, target: "txt", output: temp, pandoc: pandoc)
        } else {
            run = try DocumentEngine.convert(source: source, target: "txt", modifiers: [], output: temp, pandoc: pandoc)
        }
        guard run.succeeded else {
            throw SynthesisError(message: run.message ?? "The text could not be read from \(source.lastPathComponent). Nothing was written.")
        }
        return (try? String(contentsOf: temp, encoding: .utf8)) ?? ""
    }

    // MARK: - Voice choice (synthesis itself runs through /usr/bin/say, see convert)

    // MARK: - Voice choice

    /// An installed voice for this locale: exact language first, then any voice in the
    /// same language; highest available quality wins. Downloadable-but-not-installed
    /// voices are never triggered.
    static func voice(for locale: Locale) -> AVSpeechSynthesisVoice? {
        let installed = AVSpeechSynthesisVoice.speechVoices()
        let target = locale.identifier.lowercased()
        let languageCode = locale.language.languageCode?.identifier.lowercased() ?? target
        let exact = installed.filter { $0.language.lowercased() == target }
        let byLanguage = installed.filter { $0.language.lowercased().hasPrefix(languageCode) }
        let pool = exact.isEmpty ? byLanguage : exact
        return pool.sorted {
            if $0.quality.rawValue != $1.quality.rawValue { return $0.quality.rawValue > $1.quality.rawValue }
            return $0.name < $1.name
        }.first
    }

    /// The language a text is written in, by script — enough to pick a voice without
    /// pretending to translate. Nil when no single script dominates.
    static func scriptLocale(in text: String) -> Locale? {
        let ranges: [(ClosedRange<UInt32>, String)] = [
            (0x0900...0x097F, "hi-IN"), (0x0A80...0x0AFF, "gu-IN"), (0x0980...0x09FF, "bn-IN"),
            (0x0A00...0x0A7F, "pa-IN"), (0x0B80...0x0BFF, "ta-IN"), (0x0C00...0x0C7F, "te-IN"),
            (0x0C80...0x0CFF, "kn-IN"), (0x0D00...0x0D7F, "ml-IN"), (0x0600...0x06FF, "ar-SA"),
            (0x0590...0x05FF, "he-IL"), (0x0400...0x04FF, "ru-RU"), (0x0E00...0x0E7F, "th-TH"),
            (0x3040...0x30FF, "ja-JP"), (0xAC00...0xD7AF, "ko-KR"), (0x4E00...0x9FFF, "zh-CN")
        ]
        var counts: [String: Int] = [:]
        var letters = 0
        for scalar in text.unicodeScalars where CharacterSet.letters.contains(scalar) {
            letters += 1
            for (range, code) in ranges where range.contains(scalar.value) {
                counts[code, default: 0] += 1
                break
            }
        }
        guard let best = counts.max(by: { $0.value < $1.value }), best.value >= 10,
              best.value * 2 > letters else { return nil }
        return Locale(identifier: best.key)
    }

    private static func requestedBitrate(_ modifiers: [String]) -> Int? {
        for raw in modifiers {
            if raw.hasSuffix("kbps"), let value = Int(raw.dropLast(4)), (8 ... 320).contains(value) { return value }
            if raw.hasSuffix("k"), let value = Int(raw.dropLast()), (8 ... 320).contains(value) { return value }
        }
        return nil
    }
}
