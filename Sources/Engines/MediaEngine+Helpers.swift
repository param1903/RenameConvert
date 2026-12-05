import Foundation

/// Sizing and probing helpers for `MediaEngine`.
extension MediaEngine {
    static func probeDuration(_ source: URL, ffmpeg: String) -> Double? {
        let ffprobe = (ffmpeg as NSString).deletingLastPathComponent + "/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffprobe) else { return nil }
        let invocation = CommandInvocation(executable: ffprobe, arguments: [
            "-v", "error", "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1", source.path
        ])
        guard let result = try? CommandRunner.run(invocation, timeout: 30), result.exitCode == 0 else { return nil }
        return Double(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// What a size target leaves for the picture, with no minimum applied — used to explain a
    /// `+min` refusal honestly, before the encoder's own floor changes the number.
    static func rawBitrate(targetBytes: Int64, duration: Double, hasAudio: Bool) -> Int {
        let totalKbps = Double(targetBytes) * 8.0 / duration / 1000.0 * 0.90
        let audio = hasAudio ? (totalKbps > 700 ? 128.0 : 64.0) : 0
        return Int(totalKbps - audio)
    }

    static func bitrate(targetBytes: Int64, duration: Double, hasAudio: Bool) -> Int {
        max(80, rawBitrate(targetBytes: targetBytes, duration: duration, hasAudio: hasAudio))
    }

    /// Whether the source really has a sound track. A silent screen recording must not have
    /// 64 kbps subtracted from its picture budget just because the code assumes audio exists.
    static func hasAudioStream(_ source: URL, ffmpeg: String) -> Bool {
        let ffprobe = (ffmpeg as NSString).deletingLastPathComponent + "/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffprobe) else { return false }
        let invocation = CommandInvocation(executable: ffprobe, arguments: [
            "-v", "error", "-select_streams", "a:0",
            "-show_entries", "stream=index",
            "-of", "csv=p=0", source.path
        ])
        guard let result = try? CommandRunner.run(invocation, timeout: 20),
              result.exitCode == 0 else { return false }
        return !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The bitrate an audio file may use to fit under a size limit.
    ///
    /// The 0.92 factor leaves room for the container's own overhead, so the finished file
    /// really is under the limit rather than a little over it.
    static func audioBitrate(targetBytes: Int64, duration: Double) -> Int {
        let kbps = Double(targetBytes) * 8.0 / duration / 1000.0 * 0.92
        return max(16, Int(kbps))
    }

    static func audioBitrate(videoKbps: Int) -> Int {
        videoKbps > 700 ? 128 : videoKbps > 300 ? 96 : 64
    }

    static func targetBytes(_ modifiers: [String]) -> Int64? {
        for modifier in modifiers {
            for (suffix, multiplier) in [("mb", 1_000_000.0), ("kb", 1_000.0), ("gb", 1_000_000_000.0)] {
                guard modifier.hasSuffix(suffix) else { continue }
                let number = String(modifier.dropLast(suffix.count))
                if let value = Double(number), value > 0 {
                    return Int64(value * multiplier)
                }
            }
        }
        return nil
    }

    static func scaleHeight(_ modifiers: [String]) -> Int? {
        for modifier in modifiers where modifier.hasSuffix("p") {
            if let value = Int(modifier.dropLast()), (144 ... 4320).contains(value) { return value }
        }
        return nil
    }

    static func cleanUpPassLogs(_ base: URL) {
        let folder = base.deletingLastPathComponent()
        let prefix = base.lastPathComponent
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Height of the first video stream, used to refuse upscaling.
    static func videoHeight(_ source: URL, ffmpeg: String) -> Int? {
        let ffprobe = (ffmpeg as NSString).deletingLastPathComponent + "/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffprobe) else { return nil }
        let invocation = CommandInvocation(executable: ffprobe, arguments: [
            "-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=height",
            "-of", "csv=p=0", source.path
        ])
        guard let result = try? CommandRunner.run(invocation, timeout: 20),
              result.exitCode == 0 else { return nil }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
