import Foundation

/// Your own modifier shortcuts, stored on this Mac only.
///
/// One per line, exactly like you would type them:
///
///     web-ready = +1200px
///     share     = +1200px+privacy
///     email     = +2mb
///     podcast   = +128kbps
///
/// A preset is a typing shortcut, not a new feature: typing `photo+web-ready.jpg` is the same as
/// typing `photo+1200px.jpg`. It is expanded before the usual rules run, so every guard and every
/// error message still applies. Four useful ones are filled in on first launch; they are ordinary
/// text in Settings → Formats, so they can be changed, deleted, or added to.
enum PresetStore {
    static let key = "modifierPresets"

    /// Shown until the box is saved for the first time. Keep these few and self-explanatory.
    static let defaultText = """
    # name = +modifiers — one per line
    web-ready = +1200px
    share     = +1200px+privacy
    email     = +2mb
    podcast   = +128kbps
    """

    /// The GUI keeps presets in the app's own defaults. The CLI (and the smoke suite) can pass
    /// `RENAMECONVERT_PRESETS` instead, so testing never touches what the user saved.
    ///
    /// Inside the .app, `standard` already is the app's domain; naming that same bundle id as a
    /// *suite* makes macOS log a warning and is the wrong API. A bare binary has no bundle id, so
    /// it needs the suite name to reach the same file.
    private static var defaults: UserDefaults {
        if Bundle.main.bundleIdentifier != nil { return .standard }
        return UserDefaults(suiteName: "com.param.renameconvert") ?? .standard
    }

    static func text() -> String {
        if let override = ProcessInfo.processInfo.environment["RENAMECONVERT_PRESETS"] {
            return override
        }
        // Never saved: offer the defaults. Saved empty: the user deleted them all on purpose.
        if defaults.object(forKey: key) == nil { return defaultText }
        return defaults.string(forKey: key) ?? ""
    }

    static func save(_ text: String) {
        defaults.set(text, forKey: key)
    }

    /// Back to the built-in list (also used by the Restore defaults button).
    static func reset() {
        defaults.removeObject(forKey: key)
    }

    struct Problem {
        let line: Int
        let text: String
        let reason: String
    }

    static func definitions(_ text: String? = nil) -> [String: [String]] {
        parse(text ?? self.text()).values
    }

    /// Lines that will be skipped, with a reason, for the Settings box.
    static func problems(_ text: String? = nil) -> [Problem] {
        parse(text ?? self.text()).problems
    }

    /// The names, for the Formats tab summary.
    static func names(_ text: String? = nil) -> [String] {
        definitions(text).keys.sorted()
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

    // MARK: - Parsing

    private static func parse(_ source: String) -> (values: [String: [String]], problems: [Problem]) {
        var values: [String: [String]] = [:]
        var problems: [Problem] = []

        for (index, rawLine) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let number = index + 1

            guard let equals = line.firstIndex(of: "=") else {
                problems.append(Problem(line: number, text: line,
                                        reason: "needs a name, =, then modifiers — for example: email = +2mb"))
                continue
            }

            var name = String(line[..<equals]).trimmingCharacters(in: .whitespaces).lowercased()
            if name.hasPrefix("+") { name.removeFirst() }

            guard !name.isEmpty,
                  name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            else {
                problems.append(Problem(line: number, text: line,
                                        reason: "the name can only use letters, numbers, - and _"))
                continue
            }
            guard !ModifierRules.reserved.contains(name) else {
                problems.append(Problem(line: number, text: line,
                                        reason: "“\(name)” is a real modifier, so it cannot be a shortcut name"))
                continue
            }
            guard SpeechEngine.resolveModifierToken(name) == nil else {
                problems.append(Problem(line: number, text: line,
                                        reason: "“\(name)” chooses a speech language (+hindi-style), so it cannot be a shortcut name"))
                continue
            }
            guard !ConversionRouter.allFormats.contains(name) else {
                problems.append(Problem(line: number, text: line,
                                        reason: "“\(name)” is a file format, so it cannot be a shortcut name"))
                continue
            }

            let value = String(line[line.index(after: equals)...])
            var tokens: [String] = []
            for piece in value.split(separator: "+") {
                let token = piece.trimmingCharacters(in: .whitespaces).lowercased()
                guard !token.isEmpty else { continue }
                guard token.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "%" || $0 == "." }) else {
                    problems.append(Problem(line: number, text: line,
                                            reason: "“\(token)” has characters a modifier cannot use"))
                    tokens = []
                    break
                }
                tokens.append(token)
            }
            guard !tokens.isEmpty else {
                if !problems.contains(where: { $0.line == number }) {
                    problems.append(Problem(line: number, text: line,
                                            reason: "there are no modifiers after the ="))
                }
                continue
            }
            if let bad = tokens.first(where: { !ModifierRules.isKnown($0) }) {
                problems.append(Problem(line: number, text: line,
                                        reason: "“+\(bad)” is not a modifier I know"))
                continue
            }
            if values[name] != nil {
                problems.append(Problem(line: number, text: line,
                                        reason: "“\(name)” is defined more than once; the later line wins"))
            }
            values[name] = tokens
        }
        return (values, problems)
    }
}
