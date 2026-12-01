import Foundation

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
