import Foundation

/// `--settings <tab>` — start the app and open the Settings window on a tab.
///
/// It is the shortest route to a tab when testing: without it, the window always opens
/// on Folders and the tab has to be clicked. A tab name that does not exist is
/// **refused**, with the list of the real ones, rather than silently replaced by the
/// first tab — a typo should say so, not open somewhere else.
enum SettingsCommand {
    /// The tab the app was asked to open. Set before the app starts; the delegate opens
    /// the window on it once the app is running.
    static var requestedTab: SettingsTab?

    /// Handles the flag. Returns nil when the app should start normally (the window opens
    /// on the requested tab); a non-zero code means the flag was wrong and nothing starts.
    static func run(_ arguments: [String]) -> Int32? {
        guard let wanted = arguments.first else {
            print("✗ Usage: RenameConvert --settings <tab>")
            print("  tabs: \(SettingsTab.names)")
            return 2
        }
        guard let tab = SettingsTab.named(wanted) else {
            print("✗ Unknown tab: \(wanted)")
            print("  tabs: \(SettingsTab.names)")
            return 2
        }
        requestedTab = tab
        return nil
    }
}
