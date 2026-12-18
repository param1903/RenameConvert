import AppKit
import Combine
import SwiftUI

/// Owns the menu bar item.
///
/// SwiftUI's `MenuBarExtra` cannot give the item a tooltip, so this uses `NSStatusItem` directly:
/// the hover text says what the app is watching, and the icon is a template image that macOS
/// tints correctly for light and dark menu bars.
@MainActor
final class StatusItemController: NSObject {
    private let state = AppState.shared
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var observer: AnyCancellable?
    private var showObserver: NSObjectProtocol?

    func start() {
        guard let button = statusItem.button else { return }
        statusItem.autosaveName = "RenameConvertStatusItem"
        button.image = Self.menuBarIcon()
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePopover)
        button.setAccessibilityLabel("RenameConvert")

        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView().environmentObject(state)
        )

        observer = state.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateChrome() }
        }
        showObserver = NotificationCenter.default.addObserver(
            forName: .renameConvertShowPopover, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.showPopover() }
        }
        updateChrome()
    }

    private func updateChrome() {
        updateTooltip()
        updateBadge()
    }

    /// A red count beside the icon while failures sit unread — the popover opening clears it.
    /// Without it, a failure in a watched folder is only a sound and a row nobody may open.
    private func updateBadge() {
        guard let button = statusItem.button else { return }
        let failures = state.unreadFailures
        if failures > 0 {
            let text = failures > 9 ? "9+" : "\(failures)"
            button.attributedTitle = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor.systemRed
            ])
            button.imagePosition = .imageLeading
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
        }
    }

    /// Hover text: the name plus what is being watched, so the icon is never anonymous.
    private func updateTooltip() {
        guard let button = statusItem.button else { return }
        let names = state.watchedFolders.map(\.lastPathComponent)
        let watching: String
        if names.isEmpty {
            watching = "No folder selected — open Settings"
        } else if names.count <= 2 {
            watching = "watching " + names.joined(separator: " and ")
        } else {
            watching = "watching \(names[0]) and \(names.count - 1) more"
        }
        let paused = state.isPaused ? " · paused" : ""
        let failures = state.unreadFailures > 0 ? " · \(state.unreadFailures) failed — click to view" : ""
        button.toolTip = "RenameConvert — \(watching)\(paused)\(failures)"
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        showPopover()
    }

    /// Brings the result into view. Used by the icon and after a hand-picked conversion,
    /// so a file converted in another folder never looks like nothing happened.
    func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        state.markFailuresRead()
        updateBadge()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// 18 pt template image from the bundled PNGs (1x + 2x), so macOS tints it for light
    /// and dark menu bars. Falls back to an SF Symbol if the artwork is missing.
    static func menuBarIcon() -> NSImage? {
        guard let image = NSImage(named: NSImage.Name("MenuBarIcon")) else {
            return NSImage(systemSymbolName: "arrow.triangle.2.circlepath",
                           accessibilityDescription: "RenameConvert")
        }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }
}

/// The app shell: no SwiftUI `App` scene, so the status item and the Settings window are
/// both plain AppKit objects we control completely (tooltip, window lifetime, focus).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var status: StatusItemController?
    private let serviceProvider = FinderServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One menu-bar presence per bundle id: a second launch (double-clicking the app
        // while it is already running) would double every watcher conversion.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ownPID }
        if !others.isEmpty {
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.accessory)
        // Without a live services provider, Finder does not offer this app's services
        // even though they are declared in Info.plist and listed by `pbs -dump`.
        NSApp.servicesProvider = serviceProvider
        AppState.shared.start()
        let controller = StatusItemController()
        status = controller
        controller.start()
        // `--settings tools` (and friends): open the window on the requested tab. The tab is
        // part of the app's state, so this is the same path the UI uses.
        if let tab = CLI.requestedSettingsTab {
            AppState.shared.settingsTab = tab
            SettingsWindow.shared.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        SettingsWindow.shared.show()
        return true
    }

    /// Finder Sync extension requests arrive as `renameconvert://service?action=…&file=…`
    /// URLs (see FinderServiceProvider). Same conversions as the Services entries.
    func application(_ app: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "renameconvert" {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  components.host == "service" else { continue }
            let items = components.queryItems ?? []
            let action = items.first { $0.name == "action" }?.value ?? "convert"
            let files = items.filter { $0.name == "file" }
                .compactMap { $0.value }
                .map { URL(fileURLWithPath: $0) }
                .filter { (try? $0.resourceValues(forKeys: [URLResourceKey.isDirectoryKey]))?.isDirectory != true }
            guard !files.isEmpty else { continue }
            if action == "transcribe" {
                for (file, message) in FinderServiceProvider.transcribeFiles(files) {
                    AppState.shared.insert(ConversionRecord.make(
                        source: file, destination: nil, engine: SpeechEngine.displayName,
                        status: .failed, message: message))
                }
            } else if !FinderServiceProvider.presentChooser(for: files) {
                AppState.shared.insert(ConversionRecord.make(
                    source: files[0], destination: nil, engine: "Finder Sync", status: .failed,
                    message: "RenameConvert cannot convert \(files[0].lastPathComponent) to another format."))
            }
        }
    }

    // NOTE: no `application(_:userData:error:)` delegate fallback here — delivery is
    // provider-only (see FinderServiceProvider), so each request is handled exactly once.
}

/// The live services provider Finder calls for the Convert / Transcribe services.
/// Right-click a file in Finder → Services → Convert / Transcribe. Both feed the
/// same picked path as the popover button, so results, sounds and history behave
/// identically however a conversion was started.
@MainActor
final class FinderServiceProvider: NSObject {
    /// The last request handled, so a duplicate delivery of the same request (this macOS
    /// has been observed to deliver service invocations twice) converts exactly once.
    private var lastRequest: (key: String, at: Date)?
    static let sharedChooser = FormatChooser()

    @objc func renameConvertService(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        handle(pboard: pboard, transcribe: false, error: error)
    }

    @objc func renameConvertTranscribe(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        handle(pboard: pboard, transcribe: true, error: error)
    }

    func handle(pboard: NSPasteboard, transcribe: Bool, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        var urls = (pboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? []
        if urls.isEmpty {
            // Some senders describe the selection as path strings instead of URLs.
            urls = (pboard.pasteboardItems ?? []).compactMap { item -> URL? in
                guard let path = item.string(forType: NSPasteboard.PasteboardType.string) else { return nil }
                let candidate = URL(fileURLWithPath: path)
                return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
            }
        }
        let files = urls.filter {
            (try? $0.resourceValues(forKeys: [URLResourceKey.isDirectoryKey]))?.isDirectory != true
        }
        guard !files.isEmpty else {
            error?.pointee = "RenameConvert needs files for this." as NSString
            return
        }
        let fingerprint = (transcribe ? "transcribe:" : "convert:")
            + files.map(\.path).sorted().joined(separator: "\n")
        if let last = lastRequest, last.key == fingerprint,
           Date().timeIntervalSince(last.at) < 10 { return }
        lastRequest = (fingerprint, Date())

        if transcribe {
            for (_, message) in Self.transcribeFiles(files) {
                error?.pointee = message as NSString
            }
        } else if !Self.presentChooser(for: files) {
            error?.pointee = "RenameConvert cannot convert \(files[0].lastPathComponent) to another format." as NSString
        }
    }

    /// Transcribe each file through the picked path with the modifier + .txt target
    /// travelling along (never an on-disk rename: in a watched folder the watcher would
    /// also convert the renamed file, and the second run fails on the destination the
    /// first just wrote — hit 2026-12-10). Returns per-file plain-language errors.
    static func transcribeFiles(_ files: [URL]) -> [(URL, String)] {
        var errors: [(URL, String)] = []
        for url in files {
            if !FileManager.default.fileExists(atPath: url.path) {
                errors.append((url, "\(url.lastPathComponent) no longer exists."))
                continue
            }
            let detected = FileSignature.detect(url)
            guard let detected, MediaEngine.readable.contains(detected) else {
                errors.append((url, "\(url.lastPathComponent) is not a recording RenameConvert can transcribe."))
                continue
            }
            AppState.shared.convertPicked(url, modifiers: ["transcribe"], targetExtension: "txt")
        }
        return errors
    }

    /// Offer only what every selected file can become (the planner confirms each pairing),
    /// then convert the pick. Returns false when no format is reachable for the selection.
    @discardableResult
    static func presentChooser(for files: [URL]) -> Bool {
        guard !files.isEmpty else { return false }
        var options = FormatChooser.supportedOptions(for: files[0])
        if files.count > 1 {
            let common = Set(files.dropFirst().flatMap { FormatChooser.supportedOptions(for: $0).map(\.ext) })
            options = options.filter { common.contains($0.ext) }
        }
        guard !options.isEmpty else { return false }
        sharedChooser.choose(fileName: files[0].lastPathComponent, fileCount: files.count,
                             options: options) { option in
            guard let option else { return }
            for url in files {
                let mods = FormatChooser.modifiers(for: url, ext: option.ext) ?? option.modifiers
                // For a PDF or document becoming a picture, the router opens the pages +
                // resolution window (after typesetting a document, so the page count is real).
                AppState.shared.convertPicked(url, modifiers: mods, targetExtension: option.ext,
                                              promptPages: true)
            }
        }
        return true
    }
}

/// A single Settings window, created on first use and reused afterwards.
@MainActor
final class SettingsWindow: NSObject {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environmentObject(AppState.shared))
            let created = NSWindow(contentViewController: hosting)
            created.title = "RenameConvert Settings"
            created.styleMask = [.titled, .closable]
            created.isReleasedWhenClosed = false
            created.isOpaque = true
            created.backgroundColor = .windowBackgroundColor
            created.center()
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}