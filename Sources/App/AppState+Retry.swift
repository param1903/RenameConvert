import Foundation

extension AppState {
    /// Re-run a failed conversion on the same file. If the file has since been moved or
    /// renamed, say so instead of silently doing nothing.
    func retry(_ record: ConversionRecord) {
        let url = URL(fileURLWithPath: record.sourcePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            insert(ConversionRecord.make(
                source: url, destination: nil, engine: "Retry", status: .failed,
                message: "That file is no longer at \(url.lastPathComponent) — it was moved or renamed. Rename it again to convert it."
            ))
            return
        }
        enqueue(url, manual: true, promptPages: true)
    }
}
