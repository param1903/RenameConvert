import Foundation

/// Room on the volume, checked before a conversion starts.
///
/// A full disk is how converters lose originals: the write fails halfway, the tool reports
/// success, and the original has already gone. Refusing up front is cheap and honest.
enum DiskSpace {
    /// Bytes the volume says are available for important work (purgeable space included).
    static func freeBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// A deliberately generous estimate: four times the source, with a 64 MB floor.
    static func requiredBytes(for source: URL) -> Int64 {
        let size = BackupManager.fileSize(source)
        return max(64_000_000, size * 4)
    }
}
