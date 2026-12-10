import AVFoundation
import Foundation
import Speech

/// Speech to text, on this Mac and nowhere else.
///
/// `speech.m4a → speech.txt` (and a video with a soundtrack) is handled by Apple's Speech
/// framework. On-device recognition is *required* rather than preferred: without that flag the
/// framework uploads the recording to Apple whenever the language has no local model, which is
/// the opposite of what this app promises. A language whose model is missing is refused with
/// where to get it.
///
/// Nothing here needs a download managed by the app: macOS supplies the recogniser. The first
/// use asks for permission (System Settings → Privacy & Security → Speech Recognition).
enum SpeechEngine {
    static let displayName = "Apple Speech"

    /// The formats the transcript can be written into. `.markdown` is the same format as `.md`,
    /// so it belongs here too — otherwise a recording renamed `.md` is transcribed and the same
    /// recording renamed `.markdown` is refused as "not a document". The list itself lives in
    /// `DocumentEngine.plainTextTargets`, so it cannot drift apart from the OCR rule.
    static let textTargets: Set<String> = DocumentEngine.plainTextTargets

    /// Bounds a run: recognition has no timeout of its own and can sit for a minute and a half on
    /// a recording with no speech in it. Twice the length of the audio, floored and capped.
    static let minimumBudget: TimeInterval = 30
    static let maximumBudget: TimeInterval = 600

    struct SpeechError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The sentence a row shows when permission is missing, with where to switch it on.
    static let permissionHelp = "Speech Recognition permission is needed for this: System Settings → Privacy & Security → Speech Recognition, switch RenameConvert on, then rename the recording again. It is never sent to Apple."

    /// Only one recording at a time: handed a batch, the recogniser answers most of them
    /// "No speech detected".
    private static let turn = NSLock()

    // MARK: - Status (no prompt)

    static var authorizationStatus: SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    static var statusName: String {
        SpeechPermissionSummary.statusName(for: authorizationStatus)
    }

    /// Where the Settings → Tools language picker stores its choice (empty/absent = automatic).
    static let localeDefaultsKey = "speechLocale"

    /// The language to listen for. Priority: the QA environment pin, then a per-file
    /// language modifier (`+hindi`), then the user's saved choice in Settings (only while
    /// its model is still installed), then automatic — the system language if macOS has a
    /// model for that *region* (`en_IN` on a Mac set up in India, say), else the same
    /// language in another region (`en_US`) rather than refusing outright. Recognition
    /// still never leaves the Mac either way. There is no automatic per-file language
    /// detection: the recogniser is created for one locale, so a Hindi recording on an
    /// Indian-English Mac needs the picker, the pin, or `+hindi` in its name.
    static var locale: Locale { resolveLocale(override: nil) }

    static func resolveLocale(override: Locale?) -> Locale {
        if let tag = ProcessInfo.processInfo.environment["RENAMECONVERT_SPEECH_LOCALE"] {
            return Locale(identifier: tag)
        }
        if let override, onDevice(override) { return override }
        if let saved = UserDefaults.standard.string(forKey: localeDefaultsKey), !saved.isEmpty {
            let chosen = Locale(identifier: saved)
            if onDevice(chosen) { return chosen }
        }
        return automaticLocale
    }

    /// The language automatic selection would pick — shown in the picker's "Auto" entry.
    static var automaticLocale: Locale {
        let system = Locale.current
        if onDevice(system) { return system }
        let code = system.language.languageCode?.identifier ?? "en"
        let sameLanguage = onDeviceLocales
            .filter { ($0.language.languageCode?.identifier ?? "") == code }
            .sorted { $0.identifier < $1.identifier }
        return sameLanguage.first ?? system
    }

    /// Locales whose model is already on this Mac. The framework offers far more than it can do
    /// offline; those would be sent to Apple, so they are not offered here.
    static var onDeviceLocales: [Locale] {
        SFSpeechRecognizer.supportedLocales()
            .filter { onDevice($0) }
            .sorted { $0.identifier < $1.identifier }
    }

    static func onDevice(_ locale: Locale) -> Bool {
        SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition == true
    }

    // MARK: - Filename language modifiers (`+hindi`, `+hi-in`, …)

    private static let localesLock = NSLock()
    private static var cachedInstalled: (at: Date, locales: [Locale])?
    private static var cachedSupported: (at: Date, locales: [Locale])?

    /// Installed locales, cached briefly: resolving a filename token must not rebuild
    /// a recogniser for every offered locale on every conversion.
    static func installedLocales() -> [Locale] {
        localesLock.lock(); defer { localesLock.unlock() }
        if let cached = cachedInstalled, Date().timeIntervalSince(cached.at) < 60 { return cached.locales }
        let locales = onDeviceLocales
        cachedInstalled = (Date(), locales)
        return locales
    }

    static func supportedLocalesCached() -> [Locale] {
        localesLock.lock(); defer { localesLock.unlock() }
        if let cached = cachedSupported, Date().timeIntervalSince(cached.at) < 60 { return cached.locales }
        let locales = SFSpeechRecognizer.supportedLocales().sorted { $0.identifier < $1.identifier }
        cachedSupported = (Date(), locales)
        return locales
    }

    enum ModifierLocale {
        case installed(Locale)
        case missing(Locale)
    }

    /// Common language names a filename might use, mapped to the locale Apple uses for them.
    private static let languageAliases: [String: String] = [
        "english": "en-IN", "hindi": "hi-IN", "mandarin": "zh-CN", "chinese": "zh-CN",
        "marathi": "mr-IN", "gujarati": "gu-IN", "tamil": "ta-IN", "telugu": "te-IN",
        "bengali": "bn-IN", "punjabi": "pa-IN", "kannada": "kn-IN", "malayalam": "ml-IN",
        "urdu": "ur-PK", "japanese": "ja-JP", "korean": "ko-KR", "french": "fr-FR",
        "german": "de-DE", "spanish": "es-ES", "italian": "it-IT", "portuguese": "pt-PT",
        "russian": "ru-RU", "arabic": "ar-SA"
    ]

    /// Resolve one filename token to a speech locale: by language name (`hindi`), by full
    /// identifier (`hi-in`, `en-us`), or by bare language code (`hi`, `en`). Returns nil
    /// when the token names no language at all — the caller then treats it as an unknown
    /// modifier. A recognised language with no installed model is `.missing`, so the row
    /// can say so (and list what is installed) instead of guessing.
    static func resolveModifierToken(_ raw: String) -> ModifierLocale? {
        let key = raw.lowercased().replacingOccurrences(of: "_", with: "-")
        guard !key.isEmpty else { return nil }

        func byIdentifier(_ id: String, in list: [Locale]) -> Locale? {
            list.first { $0.identifier.lowercased() == id.lowercased() }
        }
        func byLanguage(_ code: String, in list: [Locale]) -> Locale? {
            let matches = list.filter {
                ($0.language.languageCode?.identifier ?? "").lowercased() == code
            }
            guard !matches.isEmpty else { return nil }
            let automatic = automaticLocale
            if matches.contains(automatic) { return automatic }
            return matches.sorted {
                let leftTranslit = $0.identifier.contains("translit")
                let rightTranslit = $1.identifier.contains("translit")
                if leftTranslit != rightTranslit { return !leftTranslit }
                return $0.identifier < $1.identifier
            }.first
        }

        let installed = installedLocales()
        let supported = supportedLocalesCached()
        let locale: Locale
        if let alias = languageAliases[key],
           let found = byIdentifier(alias, in: supported) ?? byIdentifier(alias, in: installed) {
            locale = found
        } else if let exact = byIdentifier(key, in: installed) ?? byIdentifier(key, in: supported) {
            locale = exact
        } else if let byCode = byLanguage(key, in: installed) ?? byLanguage(key, in: supported) {
            locale = byCode
        } else if let alias = languageAliases[key] {
            locale = Locale(identifier: alias)
        } else {
            return nil
        }
        return onDevice(locale) ? .installed(locale) : .missing(locale)
    }

    /// The locale a filename's modifiers ask for, if one of them is a language (`+hindi`).
    static func modifierLocale(in modifiers: [String]) -> Locale? {
        for raw in modifiers {
            if case .installed(let locale) = resolveModifierToken(raw) { return locale }
        }
        return nil
    }

    /// Installed identifiers for refusal messages, e.g. "en-IN, hi-IN, zh-CN".
    static var installedLocaleList: String {
        installedLocales().map(\.identifier).joined(separator: ", ")
    }

    /// Whether this process may raise the one-time permission prompt.
    ///
    /// Only the menu-bar app may. A crash report proved why: a binary executed *from a terminal*
    /// is attributed to the terminal as the responsible process, whose Info.plist has no
    /// `NSSpeechRecognitionUsageDescription`, so macOS kills the process instead of prompting.
    /// The app, launched normally, has the description and prompts once.
    ///
    /// Whether *this* process may prompt is `promptSafety` — see `SpeechEngine+PromptSafety.swift`.
    private static let promptLock = NSLock()
    private static var mayPrompt = false

    static func allowPromptFromApp() {
        promptLock.lock(); mayPrompt = true; promptLock.unlock()
    }

    private static var promptingAllowed: Bool {
        promptLock.lock(); defer { promptLock.unlock() }
        return mayPrompt
    }


    /// Ask macOS for the Speech Recognition permission, from the app's own UI.
    ///
    /// Only the app may prompt: a binary run from a terminal is attributed to the
    /// terminal as the responsible process, whose Info.plist has no
    /// `NSSpeechRecognitionUsageDescription`, so macOS kills the process instead of
    /// prompting. The command line keeps reporting the status and never asking.
    ///
    /// The call waits for the user's answer, so it must not run on the main thread.
    static func askForPermission() -> SFSpeechRecognizerAuthorizationStatus {
        guard promptingAllowed else { return SFSpeechRecognizer.authorizationStatus() }
        guard case .safe = promptSafety else { return SFSpeechRecognizer.authorizationStatus() }
        return requestAuthorization()
    }

    /// Ask once, and report the answer. Only ever called from the app.
    @discardableResult
    static func requestAuthorization() -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        let semaphore = DispatchSemaphore(value: 0)
        var answer: SFSpeechRecognizerAuthorizationStatus = .notDetermined
        SFSpeechRecognizer.requestAuthorization { status in
            answer = status
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 180)
        return answer
    }

    // MARK: - Conversion

    static func transcribe(source: URL, output: URL, locale localeOverride: Locale? = nil) throws -> EngineRun {
        let heard = try text(of: source, locale: localeOverride)
        if heard.cancelled {
            throw SpeechError(message: "Cancelled. The original was not changed.")
        }
        let trimmed = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SpeechError(message: "No speech was found in \(source.lastPathComponent). Nothing was written.")
        }
        try (trimmed + "\n").write(to: output, atomically: true, encoding: .utf8)
        var run = EngineRun()
        run.commands.append("speech: Apple Speech, on this Mac (\(heard.locale))")
        if heard.timedOut {
            run.note = "recognition ran out of time — this transcript may be incomplete"
        }
        return run
    }

    /// The transcript of a recording or of a video's soundtrack, and whether the recogniser
    /// ran out of its time budget with work still unfinished (the text is then partial).
    static func text(of url: URL, locale override: Locale? = nil) throws -> (text: String, timedOut: Bool, locale: String, cancelled: Bool) {
        let chosen = resolveLocale(override: override)

        // Stage first, deliberately: the QA fake hook below then exercises the same staging
        // and cleanup as real recognition. Returning the fake before staging (the old order)
        // meant the suite never ran this cleanup at all — which is how deleting the source
        // there shipped unnoticed on 2026-12-10.
        let spoken = try stageCopy(of: url)
        // stageCopy returns the source itself when its name already carries the right
        // media extension (the Finder-service path) — deleting that would delete the
        // user's recording after recognition (hit 2026-12-10: router then failed at the
        // Trash step and discarded the transcript).
        defer {
            if spoken != url { try? FileManager.default.removeItem(at: spoken) }
        }

        // A test hook, so the routing and the written file can be checked without the system
        // permission dialog. Named like the preset override and documented as a QA switch.
        if let fake = ProcessInfo.processInfo.environment["RENAMECONVERT_SPEECH_FAKE"] {
            return (fake, false, chosen.identifier, false)
        }
        guard let recognizer = SFSpeechRecognizer(locale: chosen) else {
            throw SpeechError(message: "There is no speech recognition for \(chosen.identifier) on this Mac.")
        }
        guard recognizer.isAvailable else {
            throw SpeechError(message: "Speech recognition for \(chosen.identifier) is not available right now.")
        }
        // Asked before permission: a language that would have to go to a server is never sent,
        // and the user is not prompted for something this app will refuse to do.
        guard recognizer.supportsOnDeviceRecognition else { throw refusal(locale: chosen) }

        switch authorizeForRecognition() {
        case .authorized:
            break
        case .denied, .restricted:
            throw SpeechError(message: "RenameConvert is not allowed to use Speech Recognition. " + permissionHelp)
        default:
            throw SpeechError(message: "Speech Recognition permission was not granted, so \(url.lastPathComponent) was not read. Nothing was written. " + permissionHelp)
        }

        turn.lock()
        defer { turn.unlock() }

        // The recogniser opens the staged copy by name (see stageCopy above).

        let request = SFSpeechURLRecognitionRequest(url: spoken)
        // Always on-device: false would send the recording to Apple for any language without a
        // local model, which is not what this app promises.
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation

        // The budget is measured from the staged copy, not the requested name: AVFoundation
        // cannot open MP3 bytes named `talk.txt`, so the duration load fails there and every
        // long recording timed out at the 30-second floor (found 2026-12-10).
        let budget = timeBudget(for: spoken)
        let heard = try recognise(recognizer: recognizer, request: request, budget: budget, name: url.lastPathComponent)
        return (heard.text, heard.timedOut, chosen.identifier, heard.cancelled)
    }

    /// Runs the recogniser and waits for it, collecting each stretch so a long recording is not
    /// reduced to its final minute.
    private static func recognise(recognizer: SFSpeechRecognizer,
                                  request: SFSpeechRecognitionRequest,
                                  budget: TimeInterval,
                                  name: String) throws -> (text: String, timedOut: Bool, cancelled: Bool) {
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var parts: [String] = []
        var failure: Error?
        var settled = false

        func settle(_ error: Error?) {
            lock.lock()
            defer { lock.unlock() }
            guard !settled else { return }
            settled = true
            failure = error
            semaphore.signal()
        }

        let task = recognizer.recognitionTask(with: request) { result, error in
            if let error {
                settle(error)
                return
            }
            guard let result else { return }
            let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
            lock.lock()
            if !text.isEmpty {
                if let last = parts.last {
                    if text == last || last.hasPrefix(text) {
                        // The same snapshot again, or an older one arriving late.
                    } else if text.hasPrefix(last) || SpeechEngine.revises(text, last) {
                        parts[parts.count - 1] = text
                    } else {
                        parts.append(text)
                    }
                } else {
                    parts.append(text)
                }
            }
            let isFinal = result.isFinal
            lock.unlock()
            if isFinal { settle(nil) }
        }

        // Poll in slices: a user cancellation stops promptly instead of at the budget.
        var timedOut = false
        var cancelled = false
        let deadline = Date().addingTimeInterval(budget)
        while true {
            if semaphore.wait(timeout: .now() + 0.25) == .success { break }
            if CancellationToken.currentForThread?.isCancelled == true { cancelled = true; break }
            if Date() >= deadline { timedOut = true; break }
        }
        task.cancel()

        lock.lock()
        let heard = parts.joined(separator: " ")
        let error = failure
        lock.unlock()

        if cancelled {
            return (heard, false, true)
        }
        if timedOut {
            // Keep whatever was heard rather than writing nothing (a very long recording
            // can outrun the capped budget); the row is labelled incomplete in `transcribe`.
            guard !heard.isEmpty else {
                throw SpeechError(message: "Nothing was transcribed from \(name) within \(Int(budget)) seconds. Nothing was written.")
            }
            return (heard, true, false)
        }
        if let error, heard.isEmpty {
            if isSilence(error) {
                throw SpeechError(message: "No speech was found in \(name). Nothing was written.")
            }
            throw SpeechError(message: "Speech recognition failed on \(name): \(error.localizedDescription)")
        }
        return (heard, false, false)
    }

    /// Whether `text` is a revised snapshot of the transcript already in `last`, rather than
    /// the start of a new stretch of speech. Partial results are snapshots of everything heard
    /// so far, and a punctuation or wording revision ("you" → "you,") breaks the prefix chain
    /// the old merge relied on — which appended the whole growing transcript again and again
    /// (found 2026-12-10 on a 15-second clip). Snapshots of one transcript stay similar in
    /// length and share a long common prefix or suffix; a new stretch starts unrelated text.
    private static func revises(_ text: String, _ last: String) -> Bool {
        guard text.count >= last.count * 4 / 5 else { return false }
        return commonPrefixLength(text, last) >= 20 || commonSuffixLength(text, last) >= 20
    }

    private static func commonPrefixLength(_ a: String, _ b: String) -> Int {
        var n = 0
        for (x, y) in zip(a, b) {
            guard x == y else { break }
            n += 1
        }
        return n
    }

    private static func commonSuffixLength(_ a: String, _ b: String) -> Int {
        var n = 0
        for (x, y) in zip(a.reversed(), b.reversed()) {
            guard x == y else { break }
            n += 1
        }
        return n
    }

    private static func authorizeForRecognition() -> SFSpeechRecognizerAuthorizationStatus {
        // Only the app asks. The command-line tool reports the current answer, which keeps a
        // terminal run from being killed for calling a protected API it cannot be granted.
        // The QA switch can force the *request*, but never past the safety check: macOS
        // answers a prompt from a terminal-launched process with a kill, not with a question.
        let forced = ProcessInfo.processInfo.environment["RENAMECONVERT_SPEECH_PROMPT"] == "1"
        guard forced || promptingAllowed else { return SFSpeechRecognizer.authorizationStatus() }
        guard case .safe = promptSafety else { return SFSpeechRecognizer.authorizationStatus() }
        return requestAuthorization()
    }

    static func refusal(locale: Locale) -> SpeechError {
        let installed = onDeviceLocales.prefix(12).map(\.identifier).joined(separator: ", ")
        let extra = installed.isEmpty
            ? "No language has a speech model on this Mac yet. Turn on Dictation in System Settings → Keyboard → Dictation (the model downloads once), then try again."
            : "On this Mac the model is installed for: \(installed). Turn on Dictation for \(locale.identifier) in System Settings → Keyboard → Dictation, or set the language with RENAMECONVERT_SPEECH_LOCALE."
        return SpeechError(message: "The on-device speech model for \(locale.identifier) is not installed, and a recording is never sent to Apple. \(extra)")
    }

    /// Nobody spoke. The SDK has no name for this number.
    static func isSilence(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == "kAFAssistantErrorDomain" && error.code == 1110
    }

    /// A copy of `url` named with its *real* format, so the recogniser can open it. Returns the
    /// original URL unchanged when its name already carries a media extension.
    private static func stageCopy(of url: URL) throws -> URL {
        let format = FileSignature.detect(url) ?? url.pathExtension.lowercased()
        let known = MediaEngine.readable.contains(format)
        if known, url.pathExtension.lowercased() == format { return url }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-speech-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("speech.\(known ? format : "m4a")")
        if FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private static func timeBudget(for url: URL) -> TimeInterval {
        let asset = AVURLAsset(url: url)
        var seconds = 0.0
        let loaded = DispatchSemaphore(value: 0)
        Task {
            if let duration = try? await asset.load(.duration) { seconds = CMTimeGetSeconds(duration) }
            loaded.signal()
        }
        _ = loaded.wait(timeout: .now() + 10)
        guard seconds.isFinite, seconds > 0 else { return minimumBudget }
        return min(max(seconds * 2, minimumBudget), maximumBudget)
    }
}
