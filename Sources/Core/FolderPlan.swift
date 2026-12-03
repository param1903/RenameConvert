import Foundation

/// A folder name that carries still-picture modifiers, e.g. `holiday+1200px` or
/// `delivery+privacy+min`.
///
/// Only modifiers that make sense for every picture in a folder are accepted. A format name
/// (`holiday+jpg`) is refused: a folder holds mixed kinds, and one extension cannot be right
/// for all of them.
struct FolderPlan {
    let stem: String
    let modifiers: [String]

    static let limit = 4

    static func parse(_ name: String) -> FolderPlan? {
        guard !name.hasPrefix("."), name.contains("+") else { return nil }
        var pieces = name.components(separatedBy: "+")
        let stem = pieces.removeFirst().trimmingCharacters(in: .whitespaces)
        guard !stem.isEmpty, !pieces.isEmpty, pieces.count <= limit else { return nil }

        let typed = pieces.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        // A preset name in a folder is the same shortcut it is in a filename.
        let modifiers = PresetStore.expand(typed)
        guard !modifiers.isEmpty, modifiers.count <= 6,
              modifiers.allSatisfy(isPictureModifier) else { return nil }
        return FolderPlan(stem: stem, modifiers: modifiers)
    }

    /// `min`, `privacy`, a quality number, a height/percentage, or a size cap.
    static func isPictureModifier(_ token: String) -> Bool {
        if token == "min" || token == "privacy" { return true }
        if let value = Int(token) { return (1 ... 100).contains(value) }

        let suffixes: [(String, ClosedRange<Double>)] = [
            ("px", 1 ... 10_000), ("%", 1 ... 200), ("kb", 0.001 ... 1_000_000),
            ("mb", 0.001 ... 1_000), ("gb", 0.001 ... 10)
        ]
        for (suffix, range) in suffixes where token.hasSuffix(suffix) {
            let number = String(token.dropLast(suffix.count))
            if let value = Double(number), range.contains(value) { return true }
        }
        return false
    }
}
