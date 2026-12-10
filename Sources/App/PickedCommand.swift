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
        // History now survives relaunches, so `records.first` may be an old row — wait for
        // a record produced by this run, not merely the first one in the list.
        let knownIDs = Set(state.records.map(\.id))
        state.convertPicked(url, reveal: false)
        // A long recording's transcription legitimately takes minutes; 120s used to give up
        // on it here even though the watcher path (the same engine) had no such limit.
        let deadline = Date().addingTimeInterval(900)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let record = state.records.first(where: { !knownIDs.contains($0.id) }) {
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
