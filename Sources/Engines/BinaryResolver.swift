import Foundation

enum ExternalTool: String, CaseIterable, Identifiable {
    case magick
    case ffmpeg
    case pandoc

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .magick: return "ImageMagick"
        case .ffmpeg: return "FFmpeg"
        case .pandoc: return "Pandoc"
        }
    }

    var brewFormula: String {
        switch self {
        case .magick: return "imagemagick"
        case .ffmpeg: return "ffmpeg"
        case .pandoc: return "pandoc"
        }
    }

    var versionArguments: [String] {
        self == .pandoc ? ["--version"] : ["-version"]
    }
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

struct CommandResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool

    var succeeded: Bool { exitCode == 0 && !timedOut }
}

/// Result of one engine attempt, including every command it ran (for the QA log).
struct EngineRun {
    var commands: [String] = []
    var exitCode: Int32 = 0
    var stderr: String = ""
    var timedOut: Bool = false

    var succeeded: Bool { exitCode == 0 && !timedOut }

    mutating func absorb(_ result: CommandResult) {
        if !result.stderr.isEmpty {
            stderr += result.stderr.hasSuffix("\n") ? result.stderr : result.stderr + "\n"
        }
        if !result.succeeded {
            exitCode = result.exitCode
            timedOut = result.timedOut
        }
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
            let candidate = "\(directory)/\(tool.rawValue)"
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

/// Runs a CLI tool, capturing exit code plus stdout/stderr without pipe deadlocks.
enum CommandRunner {
    static func run(_ invocation: CommandInvocation, timeout: TimeInterval = 1800) throws -> CommandResult {
        let fm = FileManager.default
        let outputURL = fm.temporaryDirectory.appendingPathComponent("rc-out-\(UUID().uuidString)")
        let errorURL = fm.temporaryDirectory.appendingPathComponent("rc-err-\(UUID().uuidString)")
        fm.createFile(atPath: outputURL.path, contents: nil)
        fm.createFile(atPath: errorURL.path, contents: nil)
        defer {
            try? fm.removeItem(at: outputURL)
            try? fm.removeItem(at: errorURL)
        }

        let outputHandle = try FileHandle(forWritingTo: outputURL)
        let errorHandle = try FileHandle(forWritingTo: errorURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: invocation.executable)
        process.arguments = invocation.arguments
        process.standardOutput = outputHandle
        process.standardError = errorHandle
        process.currentDirectoryURL = fm.temporaryDirectory

        var environment = ProcessInfo.processInfo.environment
        let toolPath = BinaryResolver.searchPaths.joined(separator: ":")
        environment["PATH"] = toolPath + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 5) == .timedOut {
                process.interrupt()
                _ = finished.wait(timeout: .now() + 5)
            }
        }

        try? outputHandle.close()
        try? errorHandle.close()

        let stdout = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
        let stderr = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
        return CommandResult(
            exitCode: timedOut ? -1 : process.terminationStatus,
            stdout: String(stdout.prefix(200_000)),
            stderr: String(stderr.prefix(200_000)),
            timedOut: timedOut
        )
    }
}
