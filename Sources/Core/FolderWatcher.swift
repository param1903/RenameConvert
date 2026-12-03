import Foundation

/// Remembers files this app just produced so watcher events on them are ignored.
final class OutputGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: Date] = [:]
    private let timeToLive: TimeInterval = 10

    func mark(_ url: URL) {
        lock.lock()
        entries[url.standardizedFileURL.path] = Date()
        lock.unlock()
    }

    func isRecent(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        entries = entries.filter { now.timeIntervalSince($0.value) < timeToLive }
        return entries[url.standardizedFileURL.path] != nil
    }
}

/// Watches one folder (non-recursively) with a 0.3 s debounce and reports files
/// that appeared since the last scan.
final class FolderWatcher: @unchecked Sendable {
    static let ignoredExtensions: Set<String> = [
        "crdownload", "download", "part", "tmp", "ds_store",
        "icloud", "filepart", "partial", "lnk"
    ]

    var onNewFile: ((URL) -> Void)?
    /// A folder that appeared with picture modifiers in its name, e.g. `holiday+1200px`.
    var onNewFolder: ((URL) -> Void)?
    var onError: ((String) -> Void)?

    private(set) var folder: URL?
    private var source: DispatchSourceFileSystemObject?
    private var descriptor: Int32 = -1
    private var knownNames: Set<String> = []
    private var knownFolders: Set<String> = []
    private var pendingScan: DispatchWorkItem?
    private var paused = false
    private let queue = DispatchQueue(label: "com.param.renameconvert.folderwatcher")
    private let outputs: OutputGuard

    init(outputs: OutputGuard) {
        self.outputs = outputs
    }

    // MARK: - Lifecycle

    func start(folder: URL) throws {
        var failure: Error?
        queue.sync {
            stopLocked()
            do { try startLocked(folder: folder) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    func stop() {
        queue.sync { stopLocked() }
    }

    func setPaused(_ value: Bool) {
        queue.sync {
            paused = value
            if value {
                pendingScan?.cancel()
                pendingScan = nil
            }
        }
    }

    // MARK: - Internals (queue only)

    private func startLocked(folder: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw WatcherError.folderMissing(folder)
        }

        knownNames = Set(listFiles(in: folder).map { $0.lastPathComponent })
        knownFolders = Set(listFolders(in: folder).map { $0.lastPathComponent })

        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { throw WatcherError.cannotOpen(folder) }
        descriptor = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: queue
        )
        source.setEventHandler { [weak self] in self?.scheduleScan() }
        source.setCancelHandler { close(fd) }
        source.resume()

        self.source = source
        self.folder = folder
    }

    private func stopLocked() {
        pendingScan?.cancel()
        pendingScan = nil
        source?.cancel()
        source = nil
        descriptor = -1
        folder = nil
        knownNames = []
        knownFolders = []
    }

    private func scheduleScan() {
        pendingScan?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.scan()
        }
        pendingScan = work
        queue.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func scan() {
        guard let folder else { return }
        let current = listFiles(in: folder)
        let currentNames = Set(current.map { $0.lastPathComponent })
        let addedNames = currentNames.subtracting(knownNames)
        knownNames = currentNames

        // Folders are tracked separately: a renamed folder is a batch request, a renamed
        // file is a single one.
        let currentFolders = listFolders(in: folder)
        let currentFolderNames = Set(currentFolders.map { $0.lastPathComponent })
        let addedFolders = currentFolderNames.subtracting(knownFolders)
        knownFolders = currentFolderNames

        guard !paused else { return }

        for url in current where addedNames.contains(url.lastPathComponent) {
            guard shouldProcess(url) else { continue }
            onNewFile?(url)
        }
        for url in currentFolders where addedFolders.contains(url.lastPathComponent) {
            guard FolderPlan.parse(url.lastPathComponent) != nil else { continue }
            onNewFolder?(url)
        }
    }

    private func shouldProcess(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.hasPrefix(".") { return false }
        if name.hasPrefix("renameconvert-") { return false }
        if FolderWatcher.ignoredExtensions.contains(url.pathExtension.lowercased()) { return false }
        if outputs.isRecent(url) { return false }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return false }
        return BackupManager.fileSize(url) > 0
    }

    /// Ordinary folders directly inside, never hidden and never a package (`.app`, `.photoslibrary`).
    private func listFolders(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isDirectory == true && values.isPackage != true && values.isHidden != true
        }
    }

    private func listFiles(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )) ?? []
        return contents.filter { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile != true { return false }
            return values?.isHidden != true
        }
    }
}

enum WatcherError: LocalizedError {
    case folderMissing(URL)
    case cannotOpen(URL)

    var errorDescription: String? {
        switch self {
        case .folderMissing(let url):
            return "The folder \(url.path) does not exist."
        case .cannotOpen(let url):
            return "macOS refused access to \(url.lastPathComponent). Allow it in System Settings → Privacy & Security → Files and Folders."
        }
    }
}
