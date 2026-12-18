import AppKit
import Foundation

/// `--picked <file>` — runs the *GUI* path for "Convert a File..." without clicking, so the
/// button's behaviour can be tested from the terminal. Prints the history row it produced.
/// `--transcribe <file>` is the same path the Finder Transcribe service takes: the file keeps
/// its name, and the `transcribe` modifier + `.txt` target travel with the conversion.
enum PickedCommand {
    @MainActor
    static func run(_ path: String?) -> Int32 {
        execute(path, usage: "--picked", modifiers: [], targetExtension: nil)
    }

    @MainActor
    static func runTranscribe(_ path: String?) -> Int32 {
        execute(path, usage: "--transcribe", modifiers: ["transcribe"], targetExtension: "txt")
    }

    /// `--to <ext> <file> [--pages 8-15,20] [--dpi 300] [--keep]` — the Finder Convert
    /// chooser's path for one format: no modifiers, the chosen extension (and, for a PDF
    /// or document becoming a picture, the chosen pages, resolution and keep-original
    /// tick) supplied by the caller. This is the headless form of that dialog.
    @MainActor
    static func runTo(args: [String]) -> Int32 {
        let usage = "✗ Usage: RenameConvert --to <ext> <file> [--pages 8-15,20] [--dpi 300] [--keep]"
        guard args.count >= 2, args[0] != "--pages", args[0] != "--dpi", args[0] != "--keep" else {
            print(usage)
            return 2
        }
        let ext = args[0]
        let path = args[1]
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ File not found: \(url.path)")
            return 2
        }
        var pages: [Int]?
        if let flag = args.firstIndex(of: "--pages") {
            guard flag + 1 < args.count else { print(usage); return 2 }
            let isPDF = FileSignature.detect(url) == "pdf"
            switch PageSelection.parseRanges(args[flag + 1]) {
            case .error(let message):
                print("✗ \(message)")
                return 2
            case .ranges(let ranges):
                // A PDF's page count is known now; a document's is checked after it is
                // typeset (the router resolves against the real count and refuses bad pages).
                let count = isPDF ? PageSelection.pageCount(of: url) : 10_000
                switch PageSelection.resolve(ranges, pageCount: count) {
                case .pages(let chosen):
                    pages = chosen
                case .error(let message):
                    print("✗ \(message)")
                    return 2
                }
            }
        }
        var dpi: Int?
        if let flag = args.firstIndex(of: "--dpi") {
            guard flag + 1 < args.count, let value = Int(args[flag + 1]) else { print(usage); return 2 }
            guard (PageSelection.minimumDPI ... PageSelection.maximumDPI).contains(value) else {
                print("✗ Choose a resolution between \(PageSelection.minimumDPI) and \(PageSelection.maximumDPI) dpi.")
                return 2
            }
            dpi = value
        }
        return execute(path, usage: "--to", modifiers: [], targetExtension: ext, pages: pages,
                       dpi: dpi, keepOriginal: args.contains("--keep"))
    }

    @MainActor
    private static func execute(_ path: String?, usage: String, modifiers: [String], targetExtension: String?,
                                pages: [Int]? = nil, dpi: Int? = nil, keepOriginal: Bool = false) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert \(usage) <file>")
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
        state.convertPicked(url, reveal: false, modifiers: modifiers, targetExtension: targetExtension,
                            pages: pages, dpi: dpi, keepOriginal: keepOriginal)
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
