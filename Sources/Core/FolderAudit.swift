import Foundation

/// Finds files whose *contents* disagree with their extension — the ones a rename would
/// normally fix, but which are already sitting there mislabelled.
enum FolderAudit {
    struct Mismatch: Identifiable {
        let id = UUID()
        let url: URL
        /// What the bytes really are, e.g. "tiff".
        let realFormat: String
        /// What the name asks for, e.g. "pdf".
        let target: String
    }

    /// Top level of each folder only. Generic families (`zip`, `text`) are skipped on purpose:
    /// they are not evidence enough to call a file mislabelled.
    static func scan(_ folders: [URL]) -> [Mismatch] {
        let fileManager = FileManager.default
        var seen = Set<String>()
        var found: [Mismatch] = []

        for folder in folders {
            let contents = (try? fileManager.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles])) ?? []
            for url in contents {
                guard seen.insert(url.standardizedFileURL.path).inserted else { continue }
                let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
                guard isFile else { continue }
                guard let parsed = ParsedFilename.parse(url.lastPathComponent),
                      ConversionRouter.allFormats.contains(parsed.targetExtension),
                      let detected = FileSignature.detect(url),
                      detected != "zip", detected != "text" else { continue }
                let sameExtension = url.pathExtension.lowercased() == parsed.targetExtension
                if FileSignature.alreadyMatches(source: url, detected: detected, target: parsed.targetExtension,
                                                extensionMatches: sameExtension) { continue }
                found.append(Mismatch(url: url, realFormat: detected, target: parsed.targetExtension))
            }
        }
        return found.sorted { $0.url.path < $1.url.path }
    }
}
