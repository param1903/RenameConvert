import Foundation

enum ExternalTool: String, CaseIterable, Identifiable {
    case magick, ffmpeg, pandoc, tectonic, rsvg, ghostscript

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .magick: return "ImageMagick"
        case .ffmpeg: return "FFmpeg"
        case .pandoc: return "Pandoc"
        case .tectonic: return "Tectonic"
        case .rsvg: return "librsvg"
        case .ghostscript: return "Ghostscript"
        }
    }

    var brewFormula: String {
        switch self {
        case .magick: return "imagemagick"
        case .ffmpeg: return "ffmpeg"
        case .pandoc: return "pandoc"
        case .tectonic: return "tectonic"
        case .rsvg: return "librsvg"
        case .ghostscript: return "ghostscript"
        }
    }

    /// The executable on disk. librsvg ships `rsvg-convert`, not `librsvg`;
    /// Ghostscript ships `gs`.
    var binaryName: String {
        switch self {
        case .rsvg: return "rsvg-convert"
        case .ghostscript: return "gs"
        default: return rawValue
        }
    }

    var versionArguments: [String] { self == .magick || self == .ffmpeg ? ["-version"] : ["--version"] }

    /// One plain-language line for the Settings window.
    var purpose: String {
        switch self {
        case .magick: return "Turns photos into JPEG, PNG, WebP, TIFF, HEIC, GIF, BMP or AVIF"
        case .ffmpeg: return "Turns video and audio into MP4, MOV, MP3 or M4A"
        case .pandoc: return "Turns Word, Markdown, RTF, HTML and EPUB files into each other"
        case .tectonic: return "PDF for Markdown, plain text, and documents with pictures or footnotes"
        case .rsvg: return "Draws SVG logos and icons into PNG, JPEG or PDF"
        case .ghostscript: return "Renders PDF pages so a PDF can become a picture"
        }
    }

    /// Tectonic is optional: without it everything works except PDF.
    var isRequired: Bool { self == .magick || self == .ffmpeg || self == .pandoc }
}

struct ToolInfo: Identifiable {
    let tool: ExternalTool
    let path: String?
    let version: String?

    var id: String { tool.id }
    var isAvailable: Bool { path != nil }

    var diagnosticLine: String {
        "  \(tool.displayName) (\(tool.rawValue)): \(path ?? "NOT FOUND")\(version.map { " · \($0)" } ?? "")"
    }
}

struct CommandInvocation {
    let executable: String
    let arguments: [String]

    var shellCommand: String {
        ([executable] + arguments).map(CommandInvocation.quoted).joined(separator: " ")
    }

    /// Copy-paste friendly shell quoting for the diagnostic log.
    static func quoted(_ value: String) -> String {
        if value.isEmpty { return "''" }
        let safe = value.allSatisfy { character in
            character.isLetter || character.isNumber || "-_./:@%+,".contains(character)
        }
        if safe { return value }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Cooperative cancellation for the one conversion running at a time (the work queue is
/// serial). Installed on the running thread by `ConversionRouter` so `CommandRunner` and
/// the in-process engines can poll it without threading a parameter through every engine.
final class CancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return flag
    }

    func cancel() {
        lock.lock(); flag = true; lock.unlock()
    }

    private static let threadKey = "RenameConvertCancellationToken"

    static var currentForThread: CancellationToken? {
        Thread.current.threadDictionary[threadKey] as? CancellationToken
    }

    static func installForCurrentThread(_ token: CancellationToken) {
        Thread.current.threadDictionary[threadKey] = token
    }

    static func clearForCurrentThread() {
        Thread.current.threadDictionary.removeObject(forKey: threadKey)
    }
}

struct CommandResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool
    let cancelled: Bool

    init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool, cancelled: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.cancelled = cancelled
    }

    var succeeded: Bool { exitCode == 0 && !timedOut && !cancelled }
}

/// Result of one engine attempt, including every command it ran (for the QA log).
struct EngineRun {
    var commands: [String] = []
    var exitCode: Int32 = 0
    var stderr: String = ""
    var message: String?
    /// A short remark for the success row — what the engine did that the name alone does not
    /// say (a copy that kept the streams, tags that were dropped).
    var note: String?
    var timedOut: Bool = false
    var cancelled: Bool = false

    var succeeded: Bool { exitCode == 0 && !timedOut && !cancelled }

    mutating func absorb(_ result: CommandResult) {
        if !result.stderr.isEmpty {
            stderr += result.stderr.hasSuffix("\n") ? result.stderr : result.stderr + "\n"
        }
        if result.cancelled { cancelled = true }
        if !result.succeeded {
            exitCode = result.exitCode
            timedOut = result.timedOut
        }
    }

    /// Add another engine run's commands and outcome (two steps of one conversion: typeset,
    /// then render). A failure in either step fails the whole run.
    mutating func merge(_ other: EngineRun) {
        commands += other.commands
        if !other.stderr.isEmpty {
            stderr += other.stderr.hasSuffix("\n") ? other.stderr : other.stderr + "\n"
        }
        if other.cancelled { cancelled = true }
        if other.timedOut { timedOut = true }
        if other.exitCode != 0, exitCode == 0 { exitCode = other.exitCode }
        if let message = other.message, self.message == nil { self.message = message }
        if let note = other.note { self.note = note }
    }
}

/// Finds CLI tools without relying on the user's shell PATH (GUI apps get a minimal PATH).
final class BinaryResolver: @unchecked Sendable {
    static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    private var cache: [ExternalTool: ToolInfo] = [:]
    private let lock = NSLock()

    func path(for tool: ExternalTool) -> String? {
        info(for: tool).path
    }

    func info(for tool: ExternalTool) -> ToolInfo {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[tool] { return cached }
        let resolved = resolve(tool)
        cache[tool] = resolved
        return resolved
    }

    func allTools() -> [ToolInfo] {
        ExternalTool.allCases.map { info(for: $0) }
    }

    @discardableResult
    func refresh() -> [ToolInfo] {
        lock.lock()
        cache.removeAll()
        lock.unlock()
        return allTools()
    }

    private func resolve(_ tool: ExternalTool) -> ToolInfo {
        for directory in BinaryResolver.searchPaths {
            let candidate = "\(directory)/\(tool.binaryName)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return ToolInfo(tool: tool, path: candidate, version: readVersion(tool, path: candidate))
            }
        }
        return ToolInfo(tool: tool, path: nil, version: nil)
    }

    private func readVersion(_ tool: ExternalTool, path: String) -> String? {
        let invocation = CommandInvocation(executable: path, arguments: tool.versionArguments)
        guard let result = try? CommandRunner.run(invocation, timeout: 10) else { return nil }
        let text = result.stdout.isEmpty ? result.stderr : result.stdout
        guard let line = text.split(separator: "\n").first else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
