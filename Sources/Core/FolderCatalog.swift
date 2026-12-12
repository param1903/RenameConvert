import Foundation

/// The user folders offered in Settings, and the persistence of the ticked ones.
enum FolderCatalog {
    struct Entry: Identifiable {
        let name: String
        let url: URL
        var id: String { url.path }
        var exists: Bool { FileManager.default.isDirectory(url) }
    }

    static let storageKey = "watchedFolderPaths"
    private static let legacyKey = "watchedFolderPath"

    static var standardFolders: [Entry] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let names = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
        return names.map { Entry(name: $0, url: home.appendingPathComponent($0, isDirectory: true)) }
    }

    /// Standard folders followed by any extra folder the user added by hand.
    static func entries(watched: [URL]) -> [Entry] {
        let standard = standardFolders
        let extras = watched
            .filter { url in !standard.contains { $0.url.path == url.path } }
            .map { Entry(name: $0.lastPathComponent, url: $0) }
        return standard + extras
    }

    /// Ticked folders, migrating the old single-folder setting on first launch.
    static func load() -> [URL] {
        let defaults = UserDefaults.standard
        if let paths = defaults.stringArray(forKey: storageKey) {
            return paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
                .filter { FileManager.default.isDirectory($0) }
        }
        if let legacy = defaults.string(forKey: legacyKey), !legacy.isEmpty {
            return [URL(fileURLWithPath: legacy, isDirectory: true)]
        }
        let desktop = standardFolders.first { $0.name == "Desktop" }?.url
        return desktop.map { [$0] } ?? []
    }

    static func save(_ urls: [URL]) {
        let paths = urls.map(\.path)
        UserDefaults.standard.set(paths, forKey: storageKey)
        mirrorToGroupContainer(paths)
    }

    /// The Finder Sync extension is sandboxed and cannot read this app's standard
    /// defaults domain, so the same list is mirrored into the app-group container
    /// preferences file (written by path; this app is not sandboxed).
    private static func mirrorToGroupContainer(_ paths: [String]) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.param.renameconvert/Library/Preferences", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("group.com.param.renameconvert.plist")
        (NSDictionary(dictionary: [storageKey: paths]) as NSDictionary).write(to: file, atomically: true)
    }
}

extension FileManager {
    func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
