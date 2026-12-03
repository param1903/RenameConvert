import Foundation

/// Your own modifier shortcuts, stored on this Mac only.
///
/// One per line, exactly like you would type them:
///
///     web-ready = +1200px+privacy
///     email     = +1mb
///     podcast   = +128kbps
///
/// A preset is a typing shortcut, not a new feature: typing `photo+web-ready.jpg` is the same as
/// typing `photo+1200px+privacy.jpg`. It is expanded before the usual rules run, so every guard
/// and every error message still applies.
enum PresetStore {
    static let key = "modifierPresets"

    /// The GUI keeps presets in the app's own defaults. The CLI (and the smoke suite) can pass
    /// `RENAMECONVERT_PRESETS` instead, so testing never touches what the user saved.
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: "com.param.renameconvert") ?? .standard
    }

    static func text() -> String {
        if let override = ProcessInfo.processInfo.environment["RENAMECONVERT_PRESETS"] {
            return override
        }
        return defaults.string(forKey: key) ?? ""
    }

    static func save(_ text: String) {
        defaults.set(text, forKey: key)
    }

    /// `name = +mod+mod` → `["name": ["mod", "mod"]]`. Invalid lines are skipped; the editor
    /// stays forgiving, and a bad preset still fails with a normal modifier message when used.
    static func definitions(_ text: String? = nil) -> [String: [String]] {
        let source = text ?? self.text()
        var result: [String: [String]] = [:]
        for rawLine in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let equals = line.firstIndex(of: "=")
            else { continue }

            var name = String(line[..<equals]).trimmingCharacters(in: .whitespaces).lowercased()
            if name.hasPrefix("+") { name.removeFirst() }
            guard !name.isEmpty, !ModifierRules.reserved.contains(name),
                  !ConversionRouter.allFormats.contains(name),
                  name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            else { continue }

            let value = String(line[line.index(after: equals)...])
            let tokens = value.split(separator: "+")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty }
            guard !tokens.isEmpty else { continue }
            result[name] = tokens
        }
        return result
    }

    /// Replaces preset names with their modifiers. Nested presets are allowed up to four levels;
    /// a cycle simply stops expanding.
    static func expand(_ modifiers: [String], definitions: [String: [String]]? = nil) -> [String] {
        let map = definitions ?? self.definitions()
        guard !map.isEmpty else { return modifiers }

        var current = modifiers
        var seen: Set<[String]> = [current]
        for _ in 0 ..< 4 {
            var next: [String] = []
            var changed = false
            for token in current {
                if let replacement = map[token] {
                    changed = true
                    for item in replacement where !next.contains(item) { next.append(item) }
                } else if !next.contains(token) {
                    next.append(token)
                }
            }
            guard changed, !seen.contains(next) else { break }
            seen.insert(next)
            current = next
        }
        return current
    }

    /// The names, for the Formats tab summary.
    static func names(_ text: String? = nil) -> [String] {
        definitions(text).keys.sorted()
    }
}
