import AppKit
import Foundation

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    static let maxRecords = 20
    private static let keepKey = "keepOriginals"
    private static let soundsKey = "playSounds"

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

    /// Glass/Basso on finish, unless the user switches them off in Settings.
    /// Absent key means on (the historical behaviour), so it is read by existence, not bool(forKey:).
    @Published var playSounds: Bool = true {
        didSet { UserDefaults.standard.set(playSounds, forKey: Self.soundsKey) }
    }

    /// Failures since the popover was last opened — shown as a badge on the menu bar icon.
    @Published private(set) var unreadFailures = 0

    /// Whether a conversion is running that the Cancel button can stop.
    @Published private(set) var canCancel = false
    private var currentCancellation: CancellationToken?

    /// Which Settings tab is showing. The app can open a tab on purpose.
    @Published var settingsTab: SettingsTab = .folders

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
    private let pagePresenter = PagePromptPresenter()
    private var watchers: [String: FolderWatcher] = [:]
    private let workQueue = DispatchQueue(label: "com.param.renameconvert.convert", qos: .userInitiated)
    private var lastUndo: BackupManager.TrashEntry?
    private var started = false
    private var workingDepth = 0

    init() {
        let resolver = BinaryResolver()
        let backup = BackupManager()
        let loadedFolders = FolderCatalog.load()
        self.watchedFolders = loadedFolders
        self.keepOriginals = UserDefaults.standard.bool(forKey: Self.keepKey)
        if UserDefaults.standard.object(forKey: Self.soundsKey) != nil {
            self.playSounds = UserDefaults.standard.bool(forKey: Self.soundsKey)
        }
        self.records = Self.loadHistory()
        FolderCatalog.save(loadedFolders)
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
                Task { @MainActor in self?.enqueue(file, promptPages: true) }
            }
            watcher.onNewFolder = { [weak self] folder in
                Task { @MainActor in self?.enqueueFolder(folder) }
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

    func enqueue(_ url: URL, manual: Bool = false, reveal: Bool = false, extraModifiers: [String] = [],
                 targetExtensionOverride: String? = nil, pages: [Int]? = nil, dpi: Int? = nil,
                 promptPages: Bool = false, keepOriginal: Bool = false) {
        guard manual || !isPaused else { return }
        let router = self.router
        let keep = keepOriginals || keepOriginal
        let presenter = pagePresenter
        // Only a human present at the machine is ever asked (watcher renames, Convert a
        // File…, popover drops, Retry). Headless paths pass pages/dpi themselves or take
        // the defaults (first page, 300 dpi), so the suite and CLI never wait on a window.
        let prompt: ConversionRouter.PagePrompt? = promptPages ? { info in
            presenter.ask(info)
        } : nil
        beginWorking(url)
        workQueue.async { [weak self] in
            let token = CancellationToken()
            Task { @MainActor in self?.currentCancellation = token; self?.canCancel = true }
            let outcome = router.process(url, keepOriginals: keep, extraModifiers: extraModifiers,
                                         targetExtensionOverride: targetExtensionOverride, cancellation: token,
                                         pages: pages, dpi: dpi, pagePrompt: prompt)
            Task { @MainActor in
                guard let self else { return }
                self.currentCancellation = nil
                self.canCancel = false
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

    /// A folder renamed to `name+1200px`: apply those modifiers to the pictures inside it.
    /// Runs on the same serial queue as single files, so it can never overlap a conversion.
    func enqueueFolder(_ folder: URL) {
        guard !isPaused, let plan = FolderPlan.parse(folder.lastPathComponent) else { return }
        let router = self.router
        let keep = keepOriginals
        beginWorking(folder)
        workQueue.async { [weak self] in
            let token = CancellationToken()
            Task { @MainActor in self?.currentCancellation = token; self?.canCancel = true }
            let summary = FolderJob.run(folder: folder, modifiers: plan.modifiers,
                                        router: router, keepOriginals: keep, cancellation: token) { record in
                Task { @MainActor in self?.insert(record) }
            }
            Task { @MainActor in
                guard let self else { return }
                self.currentCancellation = nil
                self.canCancel = false
                self.endWorking()
                // A batch that had any failure is a failure sound, even if most files worked:
                // the point is to hear that something needs attention.
                if self.playSounds, summary.failed > 0 {
                    NSSound(named: "Basso")?.play()
                } else if self.playSounds, summary.converted > 0 {
                    NSSound(named: "Glass")?.play()
                }
                // The modifier is consumed like it is on a file — but never rename a folder
                // that is itself being watched: that would break its watcher's path.
                let isWatchedRoot = self.watchedFolders.contains { $0.path == folder.path }
                if summary.converted > 0, !isWatchedRoot {
                    _ = FolderJob.renameToCleanName(folder, stem: plan.stem)
                }
                self.insert(ConversionRecord.make(
                    source: folder, destination: nil, engine: "Folder",
                    status: summary.failed > 0 ? .failed : .success,
                    message: "\(summary.converted) converted, \(summary.failed) failed, \(summary.skipped) skipped. Originals are in the Trash.\(token.isCancelled ? " Cancelled — remaining files were not processed." : "")"
                ))
            }
        }
    }

    /// A file the user picked explicitly. Runs exactly like a watcher event, but it works
    /// while watching is paused and does not need the folder to be ticked.
    func convertPicked(_ url: URL, reveal: Bool = true, modifiers: [String] = [], targetExtension: String? = nil,
                       pages: [Int]? = nil, dpi: Int? = nil, promptPages: Bool = false,
                       keepOriginal: Bool = false) {
        enqueue(url, manual: true, reveal: reveal, extraModifiers: modifiers,
                targetExtensionOverride: targetExtension, pages: pages, dpi: dpi,
                promptPages: promptPages, keepOriginal: keepOriginal)
    }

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

    // MARK: - Results

    private func apply(_ outcome: ConversionOutcome) {
        if let undo = outcome.undo { lastUndo = undo; canUndo = true }
        guard let record = outcome.record else { return }
        insert(record)
        // Glass is the bright success chime; Basso is the low macOS alert. They have to be
        // distinguishable without looking at the menu bar.
        if !isPaused, playSounds {
            NSSound(named: record.isSuccess ? "Glass" : "Basso")?.play()
        }
    }

    func insert(_ record: ConversionRecord) {
        records.insert(record, at: 0)
        records = Array(records.prefix(Self.maxRecords))
        if !record.isSuccess { unreadFailures += 1 }
        saveHistory()
        // QA switch: append every row where a suite (or a person) can read it. Used when a
        // conversion fails inside the app and the popover is not at hand.
        if let path = ProcessInfo.processInfo.environment["RENAMECONVERT_QA_LOG"] {
            let line = "\(record.status.rawValue) | \(record.sourceName) | \(record.message)\n"
            if let handle = FileHandle(forWritingAtPath: path) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? line.write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
    }

    /// Empties the history list. "Undo Last" keeps working — it is a separate safety net.
    func clearRecords() {
        records = []
        saveHistory()
    }

    /// Opening the popover is how failures get read; the menu bar badge clears then.
    func markFailuresRead() {
        if unreadFailures > 0 { unreadFailures = 0 }
    }

    /// Stop the conversion currently on the work queue. Its temp output is discarded
    /// and the original is left exactly as it was.
    func cancelCurrent() {
        currentCancellation?.cancel()
    }

    // MARK: - Persistent history (previous sessions' rows survive a relaunch)

    /// Where the history lives. The override exists for QA, so picked-mode checks never
    /// read or write the user's real history file.
    private static func historyURL() -> URL {
        if let path = ProcessInfo.processInfo.environment["RENAMECONVERT_HISTORY_FILE"] {
            return URL(fileURLWithPath: path)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("RenameConvert/history.json")
    }

    private static func loadHistory() -> [ConversionRecord] {
        guard let data = try? Data(contentsOf: historyURL()),
              let saved = try? JSONDecoder().decode([ConversionRecord].self, from: data) else { return [] }
        return Array(saved.prefix(maxRecords))
    }

    private func saveHistory() {
        let url = Self.historyURL()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func undoLast() {
        guard let entry = lastUndo else { return }
        restore(entry)
    }

    /// Undo one specific conversion from its history row, not only the most recent one.
    func undo(record: ConversionRecord) {
        guard let entry = record.trashEntry else { return }
        restore(entry)
    }

    private func restore(_ entry: BackupManager.TrashEntry) {
        do {
            let message = try backup.restore(entry)
            if lastUndo?.outputURL == entry.outputURL {
                lastUndo = nil
                canUndo = false
            }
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
