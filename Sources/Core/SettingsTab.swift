import Foundation

/// The tabs of the Settings window.
///
/// The tab is part of the app's state rather than of the view, so the app can open
/// a particular tab on purpose — the `--settings` helper does exactly that, and so
/// does the QA that needs the Tools tab without clicking through four tabs.
enum SettingsTab: String, CaseIterable, Hashable {
    case folders
    case formats
    case tools
    case about

    /// The tab named by the user, or nil when the name is not one of them.
    ///
    /// The names are matched loosely (case and spaces do not matter), so the
    /// command line can be typed by hand without a typo hiding behind a
    /// silently ignored flag.
    static func named(_ name: String) -> SettingsTab? {
        SettingsTab(rawValue: name.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// The names, for the usage message and for `--help`.
    static var names: String {
        allCases.map(\.rawValue).joined(separator: ", ")
    }
}
