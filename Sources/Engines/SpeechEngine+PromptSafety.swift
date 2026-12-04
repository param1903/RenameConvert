import Foundation

/// Whether this process may raise the one-time Speech Recognition prompt.
///
/// macOS attributes a permission prompt to the process that *started* the app, and checks
/// that process's Info.plist for the usage description. When the app is started by macOS
/// itself, that is the app, and the prompt appears. When the app is started by a Terminal
/// window, that is Terminal — whose Info.plist carries no
/// `NSSpeechRecognitionUsageDescription` — and macOS does not ask at all: it **kills the
/// process** (exit 134, crash report `termination.namespace = "TCC"`).
///
/// The signal is the bundle identifier macOS leaves in the environment, so the check is a
/// comparison rather than a guess. This was measured, not assumed: the same bundle, run from
/// a terminal, crashed; launched with `open -a`, by `open <path>` or from Finder, it prompted
/// and worked.
extension SpeechEngine {
    /// Whether the one-time prompt can be raised from this process, and why not when it cannot.
    enum PromptSafety {
        /// macOS will show its prompt.
        case safe
        /// The prompt cannot be raised here; the reason says what to do instead.
        case blocked(reason: String)
    }

    /// The bundle identifier macOS inherited from whoever started this process.
    ///
    /// LaunchServices sets it to the app's own identifier when it starts an app — `open -a`,
    /// Finder, a login item, the Dock. A binary started *directly from a terminal* inherits
    /// the terminal's identifier instead (`com.apple.Terminal`), and macOS then treats the
    /// terminal as the responsible process for privacy purposes.
    private static var inheritedBundleIdentifier: String? {
        ProcessInfo.processInfo.environment["__CFBundleIdentifier"]
    }

    /// A friendly name for the app that started this process, for the explanation.
    private static func name(forBundleIdentifier identifier: String) -> String {
        switch identifier {
        case "com.apple.Terminal": return "Terminal"
        case "com.apple.iTerm2": return "iTerm"
        case "com.googlecode.iterm2": return "iTerm"
        case "com.apple.finder": return "Finder"
        case "com.apple.dock": return "the Dock"
        default: return identifier
        }
    }

    /// Whether macOS can show the permission prompt to this process.
    ///
    /// Only when macOS started the app itself: then this app is the responsible process and
    /// carries the usage description. Anything else is refused *before* the prompt, because
    /// asking from there does not produce a question — it produces a crash.
    static var promptSafety: PromptSafety {
        let own = Bundle.main.bundleIdentifier
        guard let own, !own.isEmpty else {
            return .blocked(reason: "This copy of RenameConvert has no application identity, so macOS cannot ask it for the permission. Open the app from Applications instead.")
        }
        guard let inherited = inheritedBundleIdentifier else {
            return .blocked(reason: "macOS did not start this copy of RenameConvert, so it cannot show the permission prompt. Open the app from Applications or Finder instead, then press the button again.")
        }
        guard inherited == own else {
            let starter = name(forBundleIdentifier: inherited)
            return .blocked(reason: "This copy of RenameConvert was started by \(starter), not by macOS, so macOS cannot show its permission prompt here — it would close the app instead. Open RenameConvert from Applications or Finder, then press the button again.")
        }
        return .safe
    }

    /// One line about whether this process can raise the prompt. For `--speech`, and for the
    /// suite, which can therefore check the refusal without ever being granted the permission.
    static var promptSafetyDescription: String {
        switch promptSafety {
        case .safe:
            return "safe — macOS can show its one-time prompt to this process"
        case .blocked(let reason):
            return "blocked — \(reason)"
        }
    }
}
