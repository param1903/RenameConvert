import AppKit
import Speech
import SwiftUI

@main
enum RenameConvertLauncher {
    /// Kept alive for the whole run: NSApplication does not retain its delegate.
    @MainActor private static var delegate: AppDelegate?

    @MainActor
    static func main() {
        if let exitCode = CLI.handle(Array(CommandLine.arguments.dropFirst())) {
            exit(exitCode)
        }
        // This is the app proper (launched normally), so it is the one process allowed to raise
        // the one-time Speech Recognition prompt.
        SpeechEngine.allowPromptFromApp()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        Self.delegate = delegate
        app.delegate = delegate
        app.run()
    }
}

/// Terminal helpers used by QA and by Tests/smoke_test.sh.
/// Returning nil means "no CLI flag given — start the menu bar app".
enum CLI {
    /// The Settings tab the app was asked to open (`--settings tools`). Set before the app
    /// starts; the delegate opens the window on it once the app is running.
    static var requestedSettingsTab: SettingsTab? {
        get { SettingsCommand.requestedTab }
        set { SettingsCommand.requestedTab = newValue }
    }

    @MainActor
    static func handle(_ arguments: [String]) -> Int32? {
        guard let command = arguments.first else { return nil }
        let rest = Array(arguments.dropFirst())

        switch command {
        case "--help", "-h":
            printUsage()
            return 0
        case "--settings":
            // Starts the app (like a normal launch) and opens the Settings window on a tab.
            // A wrong tab name is reported rather than silently opening the first one.
            return SettingsCommand.run(rest)
        case "--tools":
            return printTools()
        case "--parse":
            return parse(rest.first)
        case "--dry-run":
            return dryRun(rest.first, keepOutput: rest.contains("--keep"))
        case "--convert":
            return convert(rest.first)
        case "--privacy-check":
            return privacyCheck(rest.first)
        case "--audit":
            return AuditCommand.run(rest.first)
        case "--transcribe":
            return PickedCommand.runTranscribe(rest.first)
        case "--formats":
            return formatsList(rest.first)
        case "--to":
            return PickedCommand.runTo(ext: rest.first, path: rest.dropFirst().first)
        case "--picked":
            return PickedCommand.run(rest.first)
        case "--space":
            return SpaceCommand.run(rest.first)
        case "--explain":
            return explain(rest.first)
        case "--folder":
            return FolderCommand.run(rest.first)
        case "--presets":
            return presets(rest.first)
        case "--speech":
            return speech(rest.first)
        case "--voices":
            for language in SpeechSynthesisEngine.installedLanguages() { print(language) }
            return 0
        case "--login":
            return login(rest.first)
        case "--render-pdf":
            return RenderPDFCommand.run(rest)
        default:
            return nil
        }
    }

    /// `--formats <file>` — the exact list the Finder Convert chooser would offer for
    /// this file, one extension per line (QA: the chooser's behaviour without the GUI).
    @MainActor
    private static func formatsList(_ path: String?) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert --formats <file>")
            return 2
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ File not found: \(url.path)")
            return 2
        }
        let options = FormatChooser.supportedOptions(for: url)
        for option in options { print(option.ext) }
        return options.isEmpty ? 1 : 0
    }

    private static func printTools() -> Int32 {
        let resolver = BinaryResolver()
        for info in resolver.allTools() {
            print("\(info.tool.rawValue)=\(info.path ?? "NOT FOUND")")
            if let version = info.version { print("  \(version)") }
        }
        return 0
    }

    private static func parse(_ filename: String?) -> Int32 {
        guard let filename else {
            print("✗ Usage: RenameConvert --parse \"clip+mute+5mb.mp4\"")
            return 2
        }
        guard let parsed = ParsedFilename.parse(filename) else {
            print("invalid: \(filename) is not a convertible filename")
            return 1
        }
        print("input: \(parsed.originalName)")
        print("stem: \(parsed.stem)")
        print("modifiers: \(parsed.modifierSummary)")
        let expanded = PresetStore.expand(parsed.modifiers)
        if expanded != parsed.modifiers {
            print("presets: \(parsed.modifiers.joined(separator: ", ")) → \(expanded.joined(separator: ", "))")
        }
        print("extension: \(parsed.typedExtension)")
        print("canonical: \(parsed.targetExtension)")
        print("output name: \(parsed.destinationName)")
        return 0
    }

    /// `--presets [defaults]` — the active shortcuts (or the built-in list), plus any line that
    /// will be skipped. `defaults` is deterministic, so the suite is not affected by the user's
    /// own edits.
    private static func presets(_ which: String?) -> Int32 {
        let text = which == "defaults" ? PresetStore.defaultText : PresetStore.text()
        let definitions = PresetStore.definitions(text)
        let problems = PresetStore.problems(text)

        if definitions.isEmpty { print("no shortcuts defined") }
        for (name, modifiers) in definitions.sorted(by: { $0.key < $1.key }) {
            print("\(name) = +\(modifiers.joined(separator: "+"))")
        }
        for problem in problems {
            print("line \(problem.line) skipped: \(problem.reason)")
        }
        return problems.isEmpty ? 0 : 1
    }

    /// `--speech [status|request|languages|summary]` — is speech to text allowed, and is the
    /// model for the system language on this Mac? `request` asks for permission (the one
    /// prompt); `status` never does; `summary` prints the wording the Settings button uses
    /// for every state, which is how the suite checks it without being granted anything.
    private static func speech(_ which: String?) -> Int32 {
        if which == "summary" {
            speechSummary()
            return 0
        }
        print("permission: \(SpeechEngine.statusName)")
        print("status: \(SpeechPermissionSummary.statusText(for: SpeechEngine.authorizationStatus))")
        print("button: \(SpeechPermissionSummary.buttonTitle(for: SpeechEngine.authorizationStatus))")
        let chosen = SpeechEngine.locale
        let ready = SpeechEngine.onDevice(chosen)
        let modelLine = SpeechPermissionSummary.modelText(locale: chosen.identifier, modelReady: ready)
        print("model: \(modelLine)")
        print("language: \(chosen.identifier)")
        if let tag = ProcessInfo.processInfo.environment["RENAMECONVERT_SPEECH_LOCALE"] {
            print("language source: RENAMECONVERT_SPEECH_LOCALE=\(tag)")
        }
        // The command line never asks: only the app can be granted speech recognition, and a
        // terminal process that asks is killed by macOS instead of being prompted.
        print("note: permission is requested by the app itself, not from the command line")
        print("prompt: \(SpeechEngine.promptSafetyDescription)")
        // QA probe: a process launched by LaunchServices can write its own answer somewhere the
        // shell can read, because a directly executed binary gets a different TCC identity.
        if let path = ProcessInfo.processInfo.environment["RENAMECONVERT_SPEECH_PROBE"] {
            let safe: Bool
            if case .safe = SpeechEngine.promptSafety { safe = true } else { safe = false }
            let text = """
            permission: \(SpeechEngine.statusName)
            language: \(SpeechEngine.locale.identifier)
            prompt: \(safe ? "safe" : "blocked")
            """
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
        if which == "languages" {
            let installed = SpeechEngine.onDeviceLocales
            print("on-device \(installed.count) of \(SFSpeechRecognizer.supportedLocales().count) offered languages")
            for locale in installed.prefix(30) { print("  \(locale.identifier)") }
            return installed.isEmpty ? 1 : 0
        }
        return 0
    }

    /// The wording of the Settings button, for every state macOS can report. A headless
    /// path for a piece of behaviour that otherwise only exists on screen — and the only
    /// way the suite can check it, since a terminal binary is never granted the permission.
    private static func speechSummary() {
        let locale = SpeechEngine.locale.identifier
        for status in [SFSpeechRecognizerAuthorizationStatus.notDetermined,
                       .authorized, .denied, .restricted] {
            let name = SpeechPermissionSummary.statusName(for: status)
            let text = SpeechPermissionSummary.statusText(for: status)
            let button = SpeechPermissionSummary.buttonTitle(for: status)
            print("\(name) | \(text) | \(button)")
        }
        print("model installed | \(SpeechPermissionSummary.modelText(locale: locale, modelReady: true))")
        print("model missing | \(SpeechPermissionSummary.modelText(locale: locale, modelReady: false))")
        print("dialog title: \(SpeechPermissionSummary.dialogTitle)")
        print("dialog message: \(SpeechPermissionSummary.dialogMessage)")
        print("prompt safety | \(SpeechEngine.promptSafetyDescription)")
    }

    /// `--explain "<engine error>"` — the guidance a failure row would show, for QA.
    private static func explain(_ text: String?) -> Int32 {
        guard let text, !text.isEmpty else {
            print("✗ Usage: RenameConvert --explain \"<engine error>\"")
            return 2
        }
        print(EngineHints.describe(text))
        return 0
    }

    private static func dryRun(_ path: String?, keepOutput: Bool) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert --dry-run <file> [--keep]")
            return 2
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ File not found: \(url.path)")
            return 2
        }
        guard let parsed = ParsedFilename.parse(url.lastPathComponent) else {
            print("invalid: \(url.lastPathComponent) is not a convertible filename")
            return 2
        }
        let output = url.deletingLastPathComponent()
            .appendingPathComponent(".renameconvert-dryrun.\(parsed.typedExtension)")
        try? FileManager.default.removeItem(at: output)

        let plan = ConversionPlanner(resolver: BinaryResolver()).makePlan(
            source: url, parsed: parsed, output: output, detected: FileSignature.detect(url)
        )
        print("input: \(url.path)")
        print("would create: \(parsed.destinationName)")
        print("engine: \(plan.engine)")

        guard let run = plan.run else {
            print("✗ \(plan.reason ?? "No converter is available.")")
            return 2
        }
        do {
            let report = try run()
            for command in report.commands { print("command: \(command)") }
            print("exit code: \(report.exitCode)")
            if !report.stderr.isEmpty {
                print("stderr: \(report.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            let validation = BackupManager.validate(url: output, expecting: parsed.targetExtension)
            print("output: \(validation.ok ? "OK (\(validation.reason))" : "FAILED — \(validation.reason)")")
            print("probe file: \(output.path)")
            if !keepOutput { try? FileManager.default.removeItem(at: output) }
            return (report.succeeded && validation.ok) ? 0 : 1
        } catch {
            print("✗ Could not run \(plan.engine): \(error.localizedDescription)")
            return 1
        }
    }

    private static func convert(_ path: String?) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert --convert <file>")
            return 2
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ File not found: \(url.path)")
            return 2
        }
        let router = ConversionRouter(
            resolver: BinaryResolver(), backup: BackupManager(), outputs: OutputGuard()
        )
        let outcome = router.process(url)
        guard let record = outcome.record else {
            print("No conversion needed: \(url.lastPathComponent) already matches its extension.")
            return 0
        }
        print("[\(record.status.rawValue.uppercased())] \(record.sourceName) → \(record.destinationName)")
        print("engine: \(record.engine)")
        if let command = record.command { print("command: \(command)") }
        print("exit code: \(record.exitCode.map(String.init) ?? "not started")")
        print("result: \(record.message)")
        if let stderr = record.stderr, !stderr.isEmpty {
            print("stderr: \(stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return record.isSuccess ? 0 : 1
    }

    /// `--privacy-check <file>` — can this file be made clean?
    ///
    /// The scrubber runs on a **copy**, so the file itself is never touched. This is the only
    /// way to exercise the scrubber directly: every conversion path writes a new file first,
    /// so a format that only exists in the wild (an icon holding a PNG with EXIF) cannot be
    /// reached through a conversion. Exit 0 when the file can be made clean, 1 when it cannot.
    private static func privacyCheck(_ path: String?) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert --privacy-check <file>")
            return 2
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ File not found: \(url.path)")
            return 2
        }
        let ext = url.pathExtension.lowercased()
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-privacy-check-\(UUID().uuidString).\(ext)")
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            if DocumentScrubber.supported.contains(ext) {
                try DocumentScrubber.scrub(copy)
            } else if let detected = FileSignature.detect(copy),
                      MediaEngine.readable.contains(detected) {
                // A recording or a video: clean it the way `+privacy` does, then look again.
                try checkMediaPrivacy(copy, detected: detected)
            } else {
                try MetadataScrubber.scrub(copy)
            }
            print("file: \(url.path)")
            print("format: \(ext)")
            print("result: clean")
            return 0
        } catch {
            print("file: \(url.path)")
            print("format: \(ext)")
            print("result: refused — \(error.localizedDescription)")
            return 1
        }
    }

    /// Cleans a copy of a recording or a video and proves that nothing identifying is left.
    private static func checkMediaPrivacy(_ copy: URL, detected: String) throws {
        let resolver = BinaryResolver()
        guard let ffmpeg = resolver.path(for: .ffmpeg) else {
            throw NSError(domain: "RenameConvert", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Checking a recording needs FFmpeg: brew install ffmpeg"
            ])
        }
        let cleaned = copy.deletingLastPathComponent()
            .appendingPathComponent("rc-privacy-check-clean-\(UUID().uuidString).\(copy.pathExtension)")
        defer { try? FileManager.default.removeItem(at: cleaned) }
        let run = try MediaEngine.privacyConvert(source: copy, target: copy.pathExtension,
                                                 modifiers: [], output: cleaned,
                                                 ffmpeg: ffmpeg, sourceFormat: detected)
        guard run.succeeded else {
            throw NSError(domain: "RenameConvert", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The recording could not be cleaned: \(run.message ?? "the engine refused it")"
            ])
        }
        let left = MediaEngine.leftoverTags(cleaned, ffmpeg: ffmpeg)
        guard left.isEmpty else {
            throw NSError(domain: "RenameConvert", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "It still carries \(left.joined(separator: ", "))."
            ])
        }
    }

    /// QA and troubleshooting helper for the login item.
    private static func login(_ action: String?) -> Int32 {
        switch action {
        case nil, "status":
            print("login item: \(LaunchAtLogin.statusText)")
            return LaunchAtLogin.isEnabled ? 0 : 1
        case "on", "off":
            do {
                try LaunchAtLogin.set(action == "on")
                print("login item: \(LaunchAtLogin.statusText)")
                return LaunchAtLogin.isEnabled ? 0 : 1
            } catch {
                print("✗ \(error.localizedDescription)")
                return 1
            }
        default:
            print("✗ Usage: RenameConvert --login status|on|off")
            return 2
        }
    }

    private static func printUsage() { print(CLIUsage.text) }
}
