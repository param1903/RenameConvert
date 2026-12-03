import Foundation

/// `--space <path>` — what the free-space guard would see, for QA.
enum SpaceCommand {
    static func run(_ path: String?) -> Int32 {
        let target = path ?? NSHomeDirectory()
        let url = URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("✗ Not found: \(url.path)")
            return 2
        }
        guard let free = DiskSpace.freeBytes(at: url) else {
            print("✗ Could not read free space for \(url.path)")
            return 1
        }
        print("free: \(BackupManager.humanSize(free)) (\(free) bytes)")
        return 0
    }
}
