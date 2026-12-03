import Foundation

extension MediaEngine {
    /// `+128kbps`, `+192k`, `+96kbps` → a bitrate for lossy audio.
    static func requestedBitrate(_ modifiers: [String]) -> Int? {
        for modifier in modifiers {
            let digits = modifier.prefix(while: { $0.isNumber })
            guard !digits.isEmpty else { continue }
            let suffix = modifier.dropFirst(digits.count)
            guard suffix == "kbps" || suffix == "k" else { continue }
            guard let value = Int(digits), (8 ... 320).contains(value) else { continue }
            return value
        }
        return nil
    }

    /// Refuse requests that cannot do what the name promises, in plain language.
    static func audioRefusal(source: URL, target: String, modifiers: [String], ffmpeg: String) -> String? {
        let sizeLimit = targetBytes(modifiers)
        let asked = requestedBitrate(modifiers) != nil || modifiers.contains("min") || sizeLimit != nil
        guard asked else { return nil }
        if losslessAudioTargets.contains(target) {
            if sizeLimit != nil {
                return "\(target.uppercased()) is a lossless format, so it cannot be made smaller to fit a size limit. Convert to MP3, M4A, AAC or OGG first."
            }
            return "\(target.uppercased()) is a lossless format, so a bitrate or +min setting does not apply. Convert to MP3, M4A, AAC or OGG to make the file smaller."
        }
        // A size limit is a promise to make the file *smaller*, so the "cannot add quality"
        // rule does not apply to it.
        guard sizeLimit == nil, let wanted = requestedBitrate(modifiers),
              let currentBps = sourceBitrate(source, ffmpeg: ffmpeg) else { return nil }
        let current = currentBps / 1000
        guard wanted > current + 8 else { return nil }
        return "This file is already \(current) kbps. Re-encoding at \(wanted) kbps cannot add quality, so nothing was changed."
    }

    /// The source's audio bitrate, when ffprobe reports one. `nil` for VBR files that do not
    /// advertise it — in that case nothing is refused.
    private static func sourceBitrate(_ source: URL, ffmpeg: String) -> Int? {
        let ffprobe = (ffmpeg as NSString).deletingLastPathComponent + "/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffprobe) else { return nil }
        let invocation = CommandInvocation(executable: ffprobe, arguments: [
            "-v", "error", "-select_streams", "a:0",
            "-show_entries", "stream=bit_rate",
            "-of", "default=noprint_wrappers=1:nokey=1", source.path
        ])
        guard let result = try? CommandRunner.run(invocation, timeout: 20),
              result.exitCode == 0 else { return nil }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
