import Foundation

/// `--audit <folder>` — the terminal version of Settings → Folders → "Check My Folders".
/// Useful for QA and for scripting; the sheet calls the same `FolderAudit`.
enum AuditCommand {
    static func run(_ path: String?) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert --audit <folder>")
            return 2
        }
        let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: folder.path) else {
            print("✗ Folder not found: \(folder.path)")
            return 2
        }
        let items = FolderAudit.scan([folder])
        guard !items.isEmpty else {
            print("Everything matches — no file needs converting.")
            return 0
        }
        for item in items {
            print("\(item.url.lastPathComponent)  is \(item.realFormat.uppercased()), name says .\(item.target)")
        }
        print("\(items.count) file(s) need attention.")
        return 0
    }
}
