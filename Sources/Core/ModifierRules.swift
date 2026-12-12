import Foundation

/// Checks that every modifier can actually be carried out on this kind of file.
///
/// The app's promise is that a name is an instruction. Silently ignoring one breaks that
/// promise: a typo like `+privacyy`, or a video height like `+1080p` on a photo, used to
/// re-encode the file and report success without doing what was asked. This refuses instead,
/// names the mistake and suggests the modifier that was probably meant.
enum ModifierRules {
    enum Kind {
        case picture, video, audio, document, pdf
    }

    /// Modifiers that are real words. Used to catch typos and to stop a preset from
    /// taking the name of a built-in.
    static let reserved: Set<String> = ["min", "privacy", "ocr", "transcribe", "keep", "mute", "force"]

    static func kind(detected: String?) -> Kind? {
        guard let detected else { return nil }
        if detected == "pdf" { return .pdf }
        if detected == "doc" || detected == "ipynb" { return .document }
        if detected == "text" || detected == "zip" { return .document }
        if ImageEngine.readable.contains(detected) { return .picture }
        if MediaEngine.videoTargets.contains(detected) || MediaEngine.readableVideo.contains(detected) {
            return .video
        }
        if MediaEngine.audioTargets.contains(detected) || detected == "opus" { return .audio }
        return nil
    }

    /// Whether this is a real modifier at all (any kind). Used by the shortcut editor.
    static func isKnown(_ raw: String) -> Bool {
        token(raw) != .unknown
    }

    /// The first problem, as a sentence the row can show; nil when the name is sound.
    static func refusal(_ parsed: ParsedFilename, detected: String?, target: String) -> String? {
        guard let kind = kind(detected: detected) else { return nil }
        for raw in parsed.modifiers {
            if let problem = refusal(raw, kind: kind, target: target, stem: parsed.stem) {
                return problem
            }
        }
        return nil
    }

    // MARK: - Tokens

    private enum Token: Equatable {
        case keep, min, privacy, ocr, transcribe, mute, force
        case quality(Int)
        case pixels(Double)
        case percent(Double)
        case height(Int)
        case size(Double, String)
        case bitrate(Int)
        /// A speech language (`+hindi`, `+hi-in`) whose model is installed — the value is its identifier.
        case language(String)
        /// A real language (`+marathi`) with no on-device model on this Mac.
        case languageMissing(String)
        case unknown
    }

    private static func token(_ raw: String) -> Token {
        switch raw {
        case "keep": return .keep
        case "min": return .min
        case "privacy": return .privacy
        case "ocr": return .ocr
        case "transcribe": return .transcribe
        case "mute": return .mute
        case "force": return .force
        default: break
        }

        if let resolved = SpeechEngine.resolveModifierToken(raw) {
            switch resolved {
            case .installed(let locale): return .language(locale.identifier)
            case .missing(let locale): return .languageMissing(locale.identifier)
            }
        }

        if raw.hasSuffix("%"), let value = Double(raw.dropLast()), (1 ... 200).contains(value) {
            return .percent(value)
        }
        if raw.hasSuffix("kbps"), let value = Double(raw.dropLast(4)), (8 ... 320).contains(value) {
            return .bitrate(Int(value))
        }
        if raw.hasSuffix("k"), let value = Double(raw.dropLast()), (8 ... 320).contains(value) {
            return .bitrate(Int(value))
        }
        if raw.hasSuffix("px"), let value = Double(raw.dropLast(2)), (1 ... 10_000).contains(value) {
            return .pixels(value)
        }
        for (suffix, limits) in [("kb", 0.001 ... 1_000_000.0), ("mb", 0.001 ... 1_000.0),
                                 ("gb", 0.001 ... 10.0)] {
            if raw.hasSuffix(suffix), let value = Double(raw.dropLast(suffix.count)),
               limits.contains(value) {
                return .size(value, suffix)
            }
        }
        if raw.hasSuffix("p"), let value = Int(raw.dropLast()), (144 ... 2160).contains(value) {
            return .height(value)
        }
        if raw.count <= 3, let value = Int(raw), (1 ... 100).contains(value) {
            return .quality(value)
        }
        return .unknown
    }

    private static func refusal(_ raw: String, kind: Kind, target: String, stem: String) -> String? {
        let parsed = token(raw)

        if parsed == .keep { return nil }

        if case .unknown = parsed {
            return unknownMessage(raw)
        }

        if case .languageMissing(let identifier) = parsed {
            return "“+\(raw)” asks for \(identifier) speech, but no on-device model for it is installed on this Mac — a recording is never sent to Apple. Installed: \(SpeechEngine.installedLocaleList). Turn the model on in System Settings → Keyboard → Dictation, or rename without +\(raw). Nothing was changed."
        }
        if case .language = parsed {
            let listening = (kind == .audio || kind == .video) && VisionEngine.textTargets.contains(target)
            let speaking = (kind == .document || kind == .pdf) && MediaEngine.audioTargets.contains(target)
            guard listening || speaking else {
                switch kind {
                case .picture:
                    return "“+\(raw)” chooses the listening language for a recording. OCR detects the language itself — rename it to \(stem)+ocr.txt."
                case .document, .pdf:
                    return "“+\(raw)” chooses the speaking language when text becomes audio. Rename a text file to \(stem)+\(raw).mp3 to hear it in that language."
                case .audio, .video:
                    return "“+\(raw)” chooses the listening language when a recording becomes text. Rename it to \(stem)+\(raw).txt."
                }
            }
            return nil
        }

        switch kind {
        case .picture:
            switch parsed {
            case .min:
                // A picture result, or a PDF made from it, can honour +min. A Word/HTML/EPUB
                // document embeds the picture bytes untouched, so accepting it there would lie.
                if target == "pdf" || ImageEngine.supported.contains(target) { return nil }
                return "“+min” shrinks a picture. A .\(target) document embeds the original picture — use +min on the picture first, then convert it."
            case .privacy, .pixels, .percent, .size, .quality, .keep, .language, .languageMissing:
                return nil
            case .ocr:
                guard VisionEngine.textTargets.contains(target) else {
                    return "“+ocr” writes the text into a .txt, .md or .markdown file. Rename it to \(stem)+ocr.txt."
                }
                return nil
            case .transcribe:
                return "“+transcribe” is for sound and video. To read text out of a picture, rename it to \(stem)+ocr.txt."
            case .height(let value):
                return "“+\(raw)” is a video height (\(value) px tall). For a picture, use +1200px for the longest side, or +50% to scale both sides."
            case .mute:
                return "“+mute” drops a video's sound track; a picture has no sound."
            case .force:
                return "“+force” only applies to a video height, like +720p+force."
            case .bitrate:
                return "“+\(raw)” is an audio bitrate. For a picture, use +80 (quality) or +2mb (size)."
            case .unknown:
                return nil
            }

        case .video:
            switch parsed {
            case .mute, .force, .height, .size, .keep, .language, .languageMissing:
                return nil
            case .min:
                // A movie can shrink as a movie; a single frame or a GIF has no movie bitrate to
                // halve, so accepting +min there would silently do nothing.
                if VisionEngine.textTargets.contains(target) {
                    return "“+min” makes a movie smaller. A .\(target) file is text — there is no bitrate to lower. Nothing was changed."
                }
                if target == "gif" {
                    return "“+min” does not apply to an animated GIF. Use +480p to make it smaller."
                }
                if ImageEngine.supported.contains(target) {
                    return "“+min” shrinks a movie. A .\(target) is a single frame — convert the video to a picture first, then rename the picture to name+min.\(target)."
                }
                return nil
            case .privacy:
                // A video's own tags are removed by copying the streams and dropping every
                // tag; a picture result is cleaned by the picture scrubber.
                guard MediaEngine.supported.contains(target) || ImageEngine.supported.contains(target) else {
                    return "“+privacy” cleans the metadata of a video, an audio file or a picture. A .\(target) result cannot be cleaned. Nothing was changed."
                }
                return nil
            case .ocr:
                return "“+ocr” reads text from a picture. To turn speech into text, rename it to \(stem).txt."
            case .transcribe:
                guard VisionEngine.textTargets.contains(target) else {
                    return "“+transcribe” writes a text file. Rename it to \(stem)+transcribe.txt."
                }
                return nil
            case .quality(let value):
                return "“+\(value)” is a picture quality setting. For a video, use +720p or +5mb."
            case .pixels, .percent:
                return "“+\(raw)” is for pictures. For a video, use +720p (height) instead."
            case .bitrate:
                return "“+\(raw)” is an audio bitrate. To make a video smaller, use +5mb or +720p."
            case .unknown:
                return nil
            }

        case .audio:
            switch parsed {
            case .min:
                if VisionEngine.textTargets.contains(target) {
                    return "“+min” makes a recording smaller. A .\(target) file is text — there is no bitrate to lower. Nothing was changed."
                }
                return nil
            case .bitrate, .size, .keep, .language, .languageMissing:
                return nil
            case .quality(let value):
                return "“+\(value)” is a picture quality setting. For audio, use +128kbps."
            case .pixels, .percent, .height:
                return "Audio has no picture size. For audio, use +128kbps (bitrate) or +2mb (file size)."
            case .mute:
                return "“+mute” drops a video's sound track; an audio file is already only sound."
            case .force:
                return "“+force” only applies to a video height, like +720p+force."
            case .privacy:
                // An audio file's own tags (title, artist, the encoder's name) are removed by
                // copying the sound and dropping every tag.
                guard MediaEngine.audioTargets.contains(target) else {
                    return "“+privacy” cleans the metadata of an audio file. A .\(target) result cannot be cleaned. Nothing was changed."
                }
                return nil
            case .ocr:
                return "“+ocr” reads text from a picture. To turn speech into text, rename it to \(stem).txt."
            case .transcribe:
                guard VisionEngine.textTargets.contains(target) else {
                    return "“+transcribe” writes a text file. Rename it to \(stem)+transcribe.txt."
                }
                return nil
            case .unknown:
                return nil
            }

        case .document, .pdf:
            switch parsed {
            case .keep, .language, .languageMissing:
                return nil
            case .privacy:
                guard DocumentScrubber.supported.contains(target)
                        || DocumentScrubber.textTargets.contains(target)
                        || MetadataScrubber.supported.contains(target) else {
                    return "“+privacy” cannot clean a .\(target) file. Nothing was changed."
                }
                return nil
            case .transcribe:
                return "“+transcribe” listens to sound and video, not to a document."
            case .bitrate:
                if MediaEngine.audioTargets.contains(target) { return nil }
                let what = kind == .pdf ? "PDF pages" : "Documents"
                return "\(what) do not take picture, video or audio settings. The modifier “+\(raw)” was not applied. Nothing was changed."
            case .min, .ocr, .quality, .pixels, .percent, .height, .size,
                 .mute, .force:
                let what = kind == .pdf ? "PDF pages" : "Documents"
                return "\(what) do not take picture, video or audio settings. The modifier “+\(raw)” was not applied. Nothing was changed."
            case .unknown:
                return nil
            }
        }
    }

    // MARK: - Typos

    private static func unknownMessage(_ raw: String) -> String {
        if let suggestion = suggestion(for: raw) {
            return "“+\(raw)” is not a modifier I know. Did you mean +\(suggestion)? Nothing was changed."
        }
        return "“+\(raw)” is not a modifier I know. Nothing was changed. The modifiers are listed in Settings → Formats."
    }

    /// A close real modifier or a close spelling of a shaped one (`1200pm` → `1200px`).
    static func suggestion(for raw: String) -> String? {
        var candidates = Array(reserved)
        candidates += ["80", "1200px", "50%", "720p", "300kb", "2mb", "1.5gb", "128kbps", "hindi", "english", "mandarin"]

        var best: (String, Int)?
        for candidate in candidates {
            let distance = editDistance(raw, candidate)
            if best == nil || distance < best!.1 { best = (candidate, distance) }
        }
        guard let best, best.1 <= 2 else { return nil }
        return best.0
    }

    /// Classic Levenshtein, small enough to run on a filename without a library.
    static func editDistance(_ a: String, _ b: String) -> Int {
        let left = Array(a), right = Array(b)
        if left.isEmpty { return right.count }
        if right.isEmpty { return left.count }
        var previous = Array(0 ... right.count)
        for i in 1 ... left.count {
            var current = [i] + Array(repeating: 0, count: right.count)
            for j in 1 ... right.count {
                let cost = left[i - 1] == right[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            previous = current
        }
        return previous[right.count]
    }
}
