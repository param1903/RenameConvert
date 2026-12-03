import Foundation

/// `--folder <path>` — applies the folder's own modifiers to the pictures inside it.
/// The same work the watcher does when a folder is renamed, without needing the menu bar.
enum FolderCommand {
    static func run(_ path: String?) -> Int32 {
        guard let path else {
            print("✗ Usage: RenameConvert --folder <path>")
            return 2
        }
        let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            print("✗ Not a folder: \(folder.path)")
            return 2
        }
        guard let plan = FolderPlan.parse(folder.lastPathComponent) else {
            print("✗ The folder name carries no picture modifiers. Rename it first, for example:")
            print("    holiday        →  holiday+1200px")
            print("    holiday        →  holiday+privacy")
            return 2
        }

        let router = ConversionRouter(resolver: BinaryResolver(), backup: BackupManager(),
                                      outputs: OutputGuard())
        print("▸ Folder: \(folder.lastPathComponent) (\(plan.modifiers.joined(separator: ", ")))")
        let summary = FolderJob.run(folder: folder, modifiers: plan.modifiers, router: router) { record in
            let status = record.isSuccess ? "SUCCESS" : "FAILED"
            print("[\(status)] \(record.sourceName) → \(record.destinationName)")
            if !record.message.isEmpty { print("   \(record.message)") }
        }
        print("summary: \(summary.converted) converted, \(summary.failed) failed, \(summary.skipped) skipped")
        if summary.truncated > 0 {
            print("note: \(summary.truncated) more file(s) were left alone (limit \(FolderJob.limit) per folder)")
        }
        if summary.converted > 0, let renamed = FolderJob.renameToCleanName(folder, stem: plan.stem) {
            print("renamed: \(renamed.lastPathComponent)")
        }
        return summary.failed > 0 ? 1 : 0
    }
}
