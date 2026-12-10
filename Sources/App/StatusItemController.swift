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

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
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