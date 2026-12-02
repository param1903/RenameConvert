import AppKit
import Foundation

/// `--picked <file>` — runs the *GUI* path for "Convert a File..." without clicking, so the
/// button's behaviour can be tested from the terminal. Prints the history row it produced.
enum PickedCommand {
    @MainActor
    static func run(_ path: String?) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert --picked <file>")
            return 2
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ File not found: \(url.path)")
            return 2
        }
        let state = AppState.shared
        state.convertPicked(url, reveal: false)
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let record = state.records.first {
                print("[\(record.status.rawValue.uppercased())] \(record.sourceName) → \(record.destinationName)")
                print("engine: \(record.engine)")
                print("result: \(record.message)")
                return record.isSuccess ? 0 : 1
            }
        }
        print("✗ Timed out waiting for the conversion")
        return 1
    }
}
