import Foundation

/// Turns a raw engine error into a sentence a person can act on.
///
/// ImageMagick reads PDF pages through Ghostscript, which it does not install itself.
/// Without this the row says "exit code 1" and the real cause stays in a log nobody opens.
/// Only errors whose cause is certain are translated; anything else is left alone rather
/// than guessed at.
enum EngineHints {
    static func message(stderr: String, engine: String) -> String? {
        let text = stderr.lowercased()
        let ghostscript = text.contains("gs: command not found")
            || (text.contains("failedtoexecutecommand") && text.contains("'gs'"))
        if ghostscript {
            return "\(engine) needs Ghostscript to read PDF pages. Install it with: brew install ghostscript — nothing was changed."
        }
        return nil
    }

    /// `--explain "<stderr>"` — what the app would say about an engine error, for QA.
    static func describe(_ text: String) -> String {
        message(stderr: text, engine: "ImageMagick") ?? "No specific guidance for this error."
    }
}
