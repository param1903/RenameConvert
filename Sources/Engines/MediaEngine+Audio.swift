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

    // MARK: - `+min` for audio

    /// `+min` is a promise relative to the source: one step down this ladder, never larger.
    ///
    /// 96 / 80 / 64 / 48 / 32 are all real MPEG-1 Layer III rates, so the same ladder works for
    /// MP3; AAC and Opus accept them too. The floor depends on the channels because 32 kbps
    /// stereo is mush while 32 kbps mono speech is fine.
    static func minLadderTarget(sourceKbps: Int, channels: Int) -> Int? {
        let floor = channels <= 1 ? 32 : 48
        let target: Int?
        switch sourceKbps {
        case 192...: target = 96
        case 129...191: target = 80
        case 97...128: target = 64
        case 65...96: target = 48
        case 49...64: target = 48
        case 33...48: target = channels <= 1 ? 32 : nil
        default: target = nil
        }
        guard let target, target < sourceKbps, target >= floor else { return nil }
        return target
    }

    /// The next rung below a target, for the "try once more if it did not shrink" step.
    static func nextLowerLadder(_ current: Int, channels: Int) -> Int? {
        let floor = channels <= 1 ? 32 : 48
        return [96, 80, 64, 48, 32].filter { $0 < current && $0 >= floor }.max()
    }

    /// Why the ladder has no answer, in words that name the floor and the way out.
    static func minRefusal(sourceKbps: Int?, channels: Int) -> String {
        let floor = channels <= 1 ? 32 : 48
        guard let sourceKbps else {
            return "RenameConvert could not read this file's bitrate, so +min cannot choose a smaller one. Nothing was changed."
        }
        if channels <= 1 {
            return "This recording is already \(sourceKbps) kbps mono — at +min's \(floor) kbps mono floor. Nothing was changed."
        }
        return "This recording is already \(sourceKbps) kbps stereo — at or below +min's \(floor) kbps stereo floor. Nothing was changed — use +32kbps if you really want it."
    }

    /// The source's audio bitrate in kbps. A stream bitrate if ffprobe reports one (CBR files);
    /// otherwise size ÷ duration, which also covers VBR — but only for audio-only sources,
    /// because a video's bytes are mostly picture.
    static func audioSourceKbps(source: URL, detected: String?, bytes: Int64, duration: Double?,
                                ffmpeg: String) -> Int? {
        if let bps = sourceBitrate(source, ffmpeg: ffmpeg), bps > 0 { return bps / 1000 }
        guard let detected, audioTargets.contains(detected), let duration, duration > 0 else { return nil }
        let kbps = Int(Double(bytes) * 8.0 / duration / 1000.0)
        return kbps > 0 ? kbps : nil
    }

    /// Channels of the first audio stream; stereo assumed when it cannot be read (safer floor).
    static func audioChannels(_ source: URL, ffmpeg: String) -> Int? {
        let ffprobe = (ffmpeg as NSString).deletingLastPathComponent + "/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffprobe) else { return nil }
        let invocation = CommandInvocation(executable: ffprobe, arguments: [
            "-v", "error", "-select_streams", "a:0",
            "-show_entries", "stream=channels",
            "-of", "csv=p=0", source.path
        ])
        guard let result = try? CommandRunner.run(invocation, timeout: 20),
              result.exitCode == 0 else { return nil }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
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
    static func sourceBitrate(_ source: URL, ffmpeg: String) -> Int? {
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
