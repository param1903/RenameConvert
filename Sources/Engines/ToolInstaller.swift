import Foundation

/// Downloads a missing command-line tool with Homebrew, from inside the app,
/// so a new user never has to open Terminal to get RenameConvert working.
@MainActor
final class ToolInstaller: ObservableObject {
    enum Phase: Equatable {
        case idle
        case installing(ExternalTool)
        case finished(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var detail: String = ""

    static var brewPath: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var hasHomebrew: Bool { brewPath != nil }

    var isInstalling: Bool {
        if case .installing = phase { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    var message: String? {
        switch phase {
        case let .finished(text), let .failed(text): return text
        default: return nil
        }
    }

    func install(_ tool: ExternalTool, then finish: @escaping () -> Void) {
        guard !isInstalling else { return }
        guard let brew = Self.brewPath else {
            phase = .failed("Homebrew is not installed on this Mac, and RenameConvert uses it to fetch tools. "
                + "Install Homebrew from https://brew.sh, then come back to this window.")
            return
        }

        phase = .installing(tool)
        detail = "Downloading \(tool.displayName). This usually takes a minute."

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let invocation = CommandInvocation(executable: brew, arguments: ["install", tool.brewFormula])
            let result = try? CommandRunner.run(invocation, timeout: 1800)
            DispatchQueue.main.async {
                guard let self else { return }
                self.detail = ""
                if let result, result.succeeded {
                    self.phase = .finished("\(tool.displayName) is installed. You can use it right away.")
                    finish()
                } else {
                    let output = (result?.stderr.isEmpty == false ? result?.stderr : result?.stdout) ?? ""
                    let tail = output.split(separator: "\n").suffix(3).joined(separator: " ")
                    self.phase = .failed(tail.isEmpty
                        ? "The download did not finish. Check your internet connection and try again."
                        : "Homebrew could not finish: \(tail)")
                }
            }
        }
    }

    func clear() { phase = .idle; detail = "" }
}