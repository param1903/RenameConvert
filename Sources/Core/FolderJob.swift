import Foundation

/// Runs one modifier set over every picture in a folder.
///
/// Deliberate limits: files directly inside only (no subfolders), at most `limit` of them,
/// hidden files and files that already carry modifiers are skipped, and a file that fails is
/// counted rather than stopping the batch. The folder is renamed to its clean name at the end
/// when that name is free, so the modifier is consumed like it is on a file.
enum FolderJob {
    struct Summary {
        var converted = 0
        var failed = 0
        var skipped = 0
        var records: [ConversionRecord] = []
        var renamedTo: URL?
        var truncated = 0
    }

    static let limit = 100

    static func run(folder: URL, modifiers: [String], router: ConversionRouter,
                    keepOriginals: Bool = false, cancellation: CancellationToken? = nil,
                    onRecord: ((ConversionRecord) -> Void)? = nil) -> Summary {
        var summary = Summary()
        let all = files(in: folder)
        summary.truncated = max(0, all.count - limit)

        for file in all.prefix(limit) {
            if cancellation?.isCancelled == true { break }
            guard let parsed = ParsedFilename.parse(file.lastPathComponent), !parsed.hasModifiers,
                  let detected = FileSignature.detect(file),
                  ImageEngine.readable.contains(detected) else {
                // Pictures only: these modifiers describe a photograph. A text file or a video
                // in the same folder is skipped and counted, not reported as a failure.
                summary.skipped += 1
                continue
            }
            let outcome = router.process(file, keepOriginals: keepOriginals, extraModifiers: modifiers, cancellation: cancellation)
            guard let record = outcome.record else {
                summary.skipped += 1
                continue
            }
            summary.records.append(record)
            if record.isSuccess { summary.converted += 1 } else { summary.failed += 1 }
            onRecord?(record)
        }
        return summary
    }

    /// `photos+1200px` → `photos`, only when nothing else already has that name.
    static func renameToCleanName(_ folder: URL, stem: String) -> URL? {
        let target = folder.deletingLastPathComponent().appendingPathComponent(stem)
        guard target.path != folder.path,
              !FileManager.default.fileExists(atPath: target.path),
              (try? FileManager.default.moveItem(at: folder, to: target)) != nil else { return nil }
        return target
    }

    /// Regular, visible files directly inside, in a stable order.
    static func files(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )) ?? []
        return contents
            .filter { url in
                let name = url.lastPathComponent
                if name.hasPrefix(".") || name.hasPrefix("renameconvert-") { return false }
                return (try? url.resourceValues(forKeys: Set(keys)))?.isRegularFile == true
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
