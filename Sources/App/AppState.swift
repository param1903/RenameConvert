import AppKit
import Foundation

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    static let maxRecords = 10
    private static let keepKey = "keepOriginals"

    @Published private(set) var records: [ConversionRecord] = []
    @Published private(set) var tools: [ToolInfo] = []
    @Published private(set) var watchedFolders: [URL]
    @Published private(set) var folderErrors: [String: String] = [:]
    @Published private(set) var canUndo = false
    /// Shown while a file is being converted, so long jobs never look like a freeze.
    @Published private(set) var workingFile: String?
    @Published private(set) var workingNote: String?
    @Published private(set) var workingStartedAt: Date?

    /// Keep originals instead of moving them to the Trash (Settings checkbox).
    @Published var keepOriginals: Bool {
        didSet { UserDefaults.standard.set(keepOriginals, forKey: Self.keepKey) }
    }

    @Published var isPaused = false {
        didSet { watchers.values.forEach { $0.setPaused(isPaused) } }
    }

    var watcherError: String? {
        guard !folderErrors.isEmpty else { return nil }
        return folderErrors.sorted { $0.key < $1.key }
            .map { "\(URL(fileURLWithPath: $0.key).lastPathComponent): \($0.value)" }
            .joined(separator: " · ")
    }

    var folderEntries: [FolderCatalog.Entry] { FolderCatalog.entries(watched: watchedFolders) }

    private let resolver: BinaryResolver
    private let backup: BackupManager
    private let router: ConversionRouter
    private let outputs = OutputGuard()
    private var watchers: [String: FolderWatcher] = [:]
    private let workQueue = DispatchQueue(label: "com.param.renameconvert.convert", qos: .userInitiated)
    private var lastUndo: BackupManager.TrashEntry?
    private var started = false
    private var workingDepth = 0

    init() {
        let resolver = BinaryResolver()
        let backup = BackupManager()
        self.watchedFolders = FolderCatalog.load()
        self.keepOriginals = UserDefaults.standard.bool(forKey: Self.keepKey)
        self.resolver = resolver
        self.backup = backup
        self.router = ConversionRouter(resolver: resolver, backup: backup, outputs: outputs)
        self.tools = resolver.allTools()
    }

    // MARK: - Watching

    func start() {
        guard !started else { return }
        started = true; syncWatchers(); tools = resolver.allTools()
    }

    /// Ticks or unticks one folder; everything else keeps running.
    func setWatched(_ url: URL, _ watched: Bool) {
        let target = url.standardizedFileURL
        if watched, !watchedFolders.contains(target) { watchedFolders.append(target) }
        if !watched { watchedFolders.removeAll { $0.path == target.path } }
        FolderCatalog.save(watchedFolders)
        syncWatchers()
    }

    func isWatched(_ url: URL) -> Bool { watchedFolders.contains { $0.path == url.standardizedFileURL.path } }

    /// Starts/stops watchers so exactly the selected folders are covered.
    private func syncWatchers() {
        let wanted = Dictionary(uniqueKeysWithValues: watchedFolders.map { ($0.path, $0) })
        for (path, watcher) in watchers where wanted[path] == nil {
            watcher.stop()
            watchers[path] = nil
            folderErrors[path] = nil
        }
        for (path, url) in wanted where watchers[path] == nil {
            let watcher = FolderWatcher(outputs: outputs)
            watcher.onNewFile = { [weak self] file in
                Task { @MainActor in self?.enqueue(file) }
            }
            watcher.onError = { [weak self] message in
                Task { @MainActor in self?.folderErrors[path] = message }
            }
            do {
                try watcher.start(folder: url)
                watchers[path] = watcher
            } catch {
                folderErrors[path] = error.localizedDescription
                insert(ConversionRecord.make(
                    source: url, destination: nil, engine: "Watcher", status: .failed,
                    message: "Cannot watch this folder: \(error.localizedDescription)"
                ))
            }
        }
    }

    func enqueue(_ url: URL, manual: Bool = false, reveal: Bool = false) {
        guard manual || !isPaused else { return }
        let router = self.router
        let keep = keepOriginals
        beginWorking(url)
        workQueue.async { [weak self] in
            let outcome = router.process(url, keepOriginals: keep)
            Task { @MainActor in
                guard let self else { return }
                self.endWorking()
                if outcome.record != nil || outcome.undo != nil {
                    self.apply(outcome)
                } else if manual {
                    // Picked by hand and nothing to do: say why instead of staying silent.
                    self.insert(ConversionRecord.make(
                        source: url, destination: nil, engine: "None", status: .success,
                        message: "Nothing to do — this file already matches its name. Rename it to another format first, for example photo.heic → photo.jpg."
                    ))
                }
                if reveal {
                    NotificationCenter.default.post(name: .renameConvertShowPopover, object: nil)
                }
            }
        }
    }

    /// A file the user picked explicitly. Runs exactly like a watcher event, but it works
    /// while watching is paused and does not need the folder to be ticked.
    func convertPicked(_ url: URL, reveal: Bool = true) { enqueue(url, manual: true, reveal: reveal) }

    // MARK: - Progress

    private func beginWorking(_ url: URL) {
        workingDepth += 1
        workingFile = url.lastPathComponent
        workingStartedAt = Date()
        workingNote = Self.workingNote(for: url)
    }

    private func endWorking() {
        workingDepth = max(0, workingDepth - 1)
        guard workingDepth == 0 else { return }
        workingFile = nil
        workingNote = nil
        workingStartedAt = nil
    }

    private static func workingNote(for url: URL) -> String? {
        guard let parsed = ParsedFilename.parse(url.lastPathComponent) else { return nil }
        if parsed.has("ocr") {
            return "The very first text reading on a Mac can take ~30 s while macOS prepares its OCR model. Later ones are instant."
        }
        if MediaEngine.supported.contains(parsed.targetExtension) {
            return "Video and audio conversions take time in proportion to the file size."
        }
        if parsed.targetExtension == "pdf" { return "The first PDF conversion can take minutes while the PDF engine downloads its parts. Later ones are quick." }
        return nil
    }

    // MARK: - Results

    private func apply(_ outcome: ConversionOutcome) {
        if let undo = outcome.undo { lastUndo = undo; canUndo = true }
        guard let record = outcome.record else { return }
        insert(record)
        if record.isSuccess, !isPaused { NSSound(named: "Glass")?.play() }
    }

    func insert(_ record: ConversionRecord) {
        records.insert(record, at: 0)
        records = Array(records.prefix(Self.maxRecords))
    }

    func undoLast() {
        guard let entry = lastUndo else { return }
        do {
            let message = try backup.restore(entry)
            lastUndo = nil
            canUndo = false
            insert(ConversionRecord.make(
                source: entry.originalURL, destination: entry.outputURL, engine: "Undo",
                status: .success, message: message
            ))
        } catch {
            insert(ConversionRecord.make(
                source: entry.originalURL, destination: entry.outputURL, engine: "Undo",
                status: .failed, message: error.localizedDescription
            ))
        }
    }

    // MARK: - Tools

    func refreshTools() { tools = resolver.refresh() }
}
