import AppKit
import Foundation

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    static let maxRecords = 10
    private static let folderKey = "watchedFolderPath"

    @Published private(set) var records: [ConversionRecord] = []
    @Published private(set) var tools: [ToolInfo] = []
    @Published private(set) var watchedFolder: URL
    @Published private(set) var canUndo = false
    @Published private(set) var watcherError: String?
    /// Shown while a file is being converted, so long jobs never look like a freeze.
    @Published private(set) var workingFile: String?
    @Published private(set) var workingNote: String?
    @Published private(set) var workingStartedAt: Date?

    @Published var isPaused = false {
        didSet { watcher.setPaused(isPaused) }
    }

    private let resolver: BinaryResolver
    private let backup: BackupManager
    private let watcher: FolderWatcher
    private let router: ConversionRouter
    private let workQueue = DispatchQueue(label: "com.param.renameconvert.convert", qos: .userInitiated)
    private var lastUndo: BackupManager.TrashEntry?
    private var started = false
    private var workingDepth = 0

    init() {
        let folder = AppState.storedFolder()
        let resolver = BinaryResolver()
        let backup = BackupManager()
        let outputs = OutputGuard()

        self.watchedFolder = folder
        self.resolver = resolver
        self.backup = backup
        self.watcher = FolderWatcher(outputs: outputs)
        self.router = ConversionRouter(resolver: resolver, backup: backup, outputs: outputs)
        self.tools = resolver.allTools()

        watcher.onNewFile = { [weak self] url in
            Task { @MainActor in self?.enqueue(url) }
        }
        watcher.onError = { [weak self] message in
            Task { @MainActor in self?.watcherError = message }
        }
    }

    // MARK: - Watching

    func start() {
        guard !started else { return }
        started = true
        restartWatcher()
        tools = resolver.allTools()
    }

    func changeFolder(to url: URL) {
        let target = url.standardizedFileURL
        guard target.path != watchedFolder.path else { return }
        watchedFolder = target
        UserDefaults.standard.set(target.path, forKey: Self.folderKey)
        restartWatcher()
    }

    private func restartWatcher() {
        watcherError = nil
        do {
            try watcher.start(folder: watchedFolder)
        } catch {
            watcherError = error.localizedDescription
            insert(ConversionRecord.make(
                source: watchedFolder, destination: nil, engine: "Watcher", status: .failed,
                message: "Cannot watch this folder: \(error.localizedDescription)"
            ))
        }
    }

    private func enqueue(_ url: URL) {
        guard !isPaused else { return }
        let router = self.router
        beginWorking(url)
        workQueue.async { [weak self] in
            let outcome = router.process(url)
            Task { @MainActor in
                guard let self else { return }
                self.endWorking()
                if outcome.record != nil || outcome.undo != nil { self.apply(outcome) }
            }
        }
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

    private static func workingNote(for url: URL) -> String? {
        guard let parsed = ParsedFilename.parse(url.lastPathComponent) else { return nil }
        if parsed.has("ocr") {
            return "The very first text reading on a Mac can take ~30 s while macOS prepares its OCR model. Later ones are instant."
        }
        if MediaEngine.supported.contains(parsed.targetExtension) {
            return "Video and audio conversions take time in proportion to the file size."
        }
        return nil
    }

    // MARK: - Results

    private func apply(_ outcome: ConversionOutcome) {
        if let undo = outcome.undo { lastUndo = undo; canUndo = true }
        guard let record = outcome.record else { return }
        insert(record)
        if record.isSuccess, !isPaused { NSSound(named: "Glass")?.play() }
    }

    private func insert(_ record: ConversionRecord) {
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

    // MARK: - Tools & clipboard

    func refreshTools() {
        tools = resolver.refresh()
    }

    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func copyErrorLog() {
        copy(diagnosticText())
    }

    func diagnosticText() -> String {
        ConversionRecord.diagnosticReport(
            watchedFolder: watchedFolder.path,
            watcherState: watcherError.map { "error — \($0)" } ?? (isPaused ? "paused" : "active"),
            tools: tools,
            records: records
        )
    }

    // MARK: - Storage

    private static func storedFolder() -> URL {
        let fm = FileManager.default
        if let path = UserDefaults.standard.string(forKey: folderKey), !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if fm.fileExists(atPath: url.path) { return url }
        }
        let desktop = fm.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        if fm.fileExists(atPath: desktop.path) { return desktop }
        return fm.homeDirectoryForCurrentUser
    }
}
