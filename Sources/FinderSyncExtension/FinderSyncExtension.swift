import AppKit
import FinderSync

/// Finder Sync extension: a badge on items in watched folders, and a RenameConvert
/// submenu (Convert / Transcribe) in Finder's context menu. Compiled directly by
/// build_app.sh (SwiftPM has no app-extension product) and embedded as an .appex;
/// all conversion work happens in the main app, reached over a `renameconvert://`
/// URL. Monitored directories are the home folder (so the menu works anywhere the
/// user keeps files) plus every watched folder outside it.
final class FinderSyncExtension: FIFinderSync {
    private static let badgeID = "watched"
    private static let mediaExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "flac", "ogg", "opus", "aiff",
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "wmv", "flv", "ts", "m2ts"
    ]

    private static var badgeConfigured = false

    override init() {
        super.init()
        let controller = FIFinderSyncController.default()
        var monitored: Set<URL> = [URL(fileURLWithPath: NSHomeDirectory())]
        for path in Self.watchedFolderPaths() {
            monitored.insert(URL(fileURLWithPath: path))
        }
        controller.directoryURLs = monitored
    }

    // MARK: - Badge

    override func requestBadgeIdentifier(for url: URL) {
        let controller = FIFinderSyncController.default()
        if !Self.badgeConfigured {
            Self.badgeConfigured = true
            controller.setBadgeImage(Self.badgeImage(), label: "Watching", forBadgeIdentifier: Self.badgeID)
        }
        controller.setBadgeIdentifier(Self.isWatchedItem(url) ? Self.badgeID : "", for: url)
    }

    private static func badgeImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(ovalIn: NSRect(x: 4, y: 4, width: 24, height: 24)).fill()
        ("↻" as NSString).draw(at: NSPoint(x: 9, y: 8), withAttributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        image.unlockFocus()
        return image
    }

    // MARK: - Menu

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems else { return nil }
        let selected = FIFinderSyncController.default().selectedItemURLs() ?? []
        let files = selected.filter {
            (try? $0.resourceValues(forKeys: [URLResourceKey.isDirectoryKey]))?.isDirectory != true
        }
        guard !files.isEmpty else { return nil }

        // Finder flattens a bare returned menu into the context menu, so the items
        // must sit inside a submenu item to appear grouped under “RenameConvert”
        // (seen flat in the menu 2026-12-12 — a menu title alone is not enough).
        let submenu = NSMenu(title: "RenameConvert")
        let convertItem = NSMenuItem(title: "Convert…", action: #selector(convertAction(_:)), keyEquivalent: "")
        convertItem.target = self
        submenu.addItem(convertItem)

        let transcribeItem = NSMenuItem(title: "Transcribe", action: #selector(transcribeAction(_:)), keyEquivalent: "")
        transcribeItem.target = self
        transcribeItem.isEnabled = files.contains {
            Self.mediaExtensions.contains($0.pathExtension.lowercased())
        }
        submenu.addItem(transcribeItem)

        let item = NSMenuItem(title: "RenameConvert", action: nil, keyEquivalent: "")
        item.submenu = submenu
        let menu = NSMenu(title: "RenameConvert")
        menu.addItem(item)
        return menu
    }

    @objc func convertAction(_ sender: Any?) {
        openInMainApp(action: "convert")
    }

    @objc func transcribeAction(_ sender: Any?) {
        openInMainApp(action: "transcribe")
    }

    private func openInMainApp(action: String) {
        let selected = FIFinderSyncController.default().selectedItemURLs() ?? []
        var files = selected.filter {
            (try? $0.resourceValues(forKeys: [URLResourceKey.isDirectoryKey]))?.isDirectory != true
        }
        if action == "transcribe" {
            files = files.filter { Self.mediaExtensions.contains($0.pathExtension.lowercased()) }
        }
        guard !files.isEmpty else { return }

        var components = URLComponents()
        components.scheme = "renameconvert"
        components.host = "service"
        components.queryItems = [URLQueryItem(name: "action", value: action)]
            + files.map { URLQueryItem(name: "file", value: $0.path) }
        guard let url = components.url else { return }

        let appURL = URL(fileURLWithPath: "/Applications/RenameConvert.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.open([url], withApplicationAt: appURL,
                                    configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Watched folders (shared defaults with the main app)

    private static func isWatchedItem(_ url: URL) -> Bool {
        let path = url.path
        return watchedFolderPaths().contains { watched in
            path == watched || path.hasPrefix(watched.hasSuffix("/") ? watched : watched + "/")
        }
    }

    private static func watchedFolderPaths() -> [String] {
        // Sandboxed: the shared list lives in the app-group container (the main app
        // mirrors it there — see FolderCatalog.mirrorToGroupContainer).
        if let group = UserDefaults(suiteName: "group.com.param.renameconvert"),
           let paths = group.stringArray(forKey: "watchedFolderPaths"), !paths.isEmpty {
            return paths
        }
        guard let defaults = UserDefaults(suiteName: "com.param.renameconvert") else { return [] }
        if let paths = defaults.stringArray(forKey: "watchedFolderPaths"), !paths.isEmpty {
            return paths
        }
        if let single = defaults.string(forKey: "watchedFolderPath"), !single.isEmpty {
            return [single]
        }
        return []
    }
}
