import Foundation

/// Runs a CLI tool, capturing exit code plus stdout/stderr without pipe deadlocks.
enum CommandRunner {
    static func run(_ invocation: CommandInvocation, timeout: TimeInterval = 1800) throws -> CommandResult {
        let token = CancellationToken.currentForThread
        if token?.isCancelled == true {
            return CommandResult(exitCode: -1, stdout: "", stderr: "", timedOut: false, cancelled: true)
        }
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

        // Poll in slices so a user cancellation (or the deadline) stops the tool promptly
        // instead of only at the overall timeout. Engines write to a temp file, so killing
        // the subprocess mid-write leaves the original exactly as it was.
        var timedOut = false
        var cancelled = false
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if finished.wait(timeout: .now() + 0.2) == .success { break }
            if token?.isCancelled == true {
                cancelled = true
                process.terminate()
                if finished.wait(timeout: .now() + 2) == .timedOut {
                    process.interrupt()
                    _ = finished.wait(timeout: .now() + 5)
                }
                break
            }
            if Date() >= deadline {
                timedOut = true
                process.terminate()
                if finished.wait(timeout: .now() + 5) == .timedOut {
                    process.interrupt()
                    _ = finished.wait(timeout: .now() + 5)
                }
                break
            }
        }

        try? outputHandle.close()
        try? errorHandle.close()

        let stdout = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
        let stderr = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
        return CommandResult(
            exitCode: (timedOut || cancelled) ? -1 : process.terminationStatus,
            stdout: String(stdout.prefix(200_000)),
            stderr: String(stderr.prefix(200_000)),
            timedOut: timedOut,
            cancelled: cancelled
        )
    }
}
