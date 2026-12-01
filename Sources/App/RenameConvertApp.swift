import AppKit
import SwiftUI

@main
enum RenameConvertLauncher {
    static func main() {
        if let exitCode = CLI.handle(Array(CommandLine.arguments.dropFirst())) {
            exit(exitCode)
        }
        RenameConvertApp.main()
    }
}

@MainActor
struct RenameConvertApp: App {
    @StateObject private var state = AppState.shared

    init() {
        AppState.shared.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView()
                .environmentObject(state)
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(state)
        }
    }
}

/// Terminal helpers used by QA and by Tests/smoke_test.sh.
/// Returning nil means "no CLI flag given — start the menu bar app".
enum CLI {
    static func handle(_ arguments: [String]) -> Int32? {
        guard let command = arguments.first else { return nil }
        let rest = Array(arguments.dropFirst())

        switch command {
        case "--help", "-h":
            printUsage()
            return 0
        case "--tools":
            return printTools()
        case "--parse":
            return parse(rest.first)
        case "--dry-run":
            return dryRun(rest.first, keepOutput: rest.contains("--keep"))
        case "--convert":
            return convert(rest.first)
        default:
            return nil
        }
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
        print("extension: \(parsed.typedExtension)")
        print("canonical: \(parsed.targetExtension)")
        print("output name: \(parsed.destinationName)")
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

        let router = ConversionRouter(
            resolver: BinaryResolver(), backup: BackupManager(), outputs: OutputGuard()
        )
        let plan = router.makePlan(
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
            let validation = BackupManager.validate(url: output)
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

    private static func printUsage() {
        print("""
        RenameConvert \(AppInfo.version) — \(AppInfo.milestone)

        Running with no arguments starts the menu bar app.

        QA helpers:
          --tools                 Show where magick / ffmpeg / pandoc were found
          --parse "<filename>"    Explain how a filename will be interpreted
          --dry-run <file>        Convert to a hidden probe file; original is never touched
                                  (add --keep to inspect the probe file)
          --convert <file>        Full pipeline: convert, then move the original to the Trash
                                  (name it ...+keep.ext to leave the original in place)

        Supported now:
          images:    jpg png webp heic tiff gif bmp avif  (+min, +NN quality)
          video:     mp4 mov m4v mkv webm avi             (+mute, +5mb, +720p)
          audio:     mp3 m4a aac wav flac ogg
          documents: md docx odt rtf html epub tex txt
          OCR:       image renamed to name+ocr.txt
          originals: +keep leaves the original next to the converted file
        """)
    }
}
