import Foundation

/// Audio/video conversions through FFmpeg.
///
/// Modifiers: `mute` (drop the audio track), `5mb` / `500kb` (keep the file under that size),
/// `720p` (scale to that height, width follows proportionally).
struct MediaEngine {
    static let displayName = "FFmpeg"
    static let videoTargets: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi"]
    static let audioTargets: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg"]
    static let supported = videoTargets.union(audioTargets)

    static func convert(source: URL, target: String, modifiers: [String], output: URL, ffmpeg: String) throws -> EngineRun {
        var run = EngineRun()
        let muted = modifiers.contains("mute")
        let scale = scaleHeight(modifiers)

        if audioTargets.contains(target) {
            let invocation = audioCommand(source: source, target: target, output: output, ffmpeg: ffmpeg)
            run.commands.append(invocation.shellCommand)
            run.absorb(try CommandRunner.run(invocation))
            return run
        }

        if let limit = targetBytes(modifiers),
           let duration = probeDuration(source, ffmpeg: ffmpeg),
           duration > 1 {
            var videoKbps = bitrate(targetBytes: limit, duration: duration, hasAudio: !muted)
            for attempt in 0 ..< 3 {
                let audioKbps = muted ? nil : audioBitrate(videoKbps: videoKbps)
                let passLog = FileManager.default.temporaryDirectory
                    .appendingPathComponent("rc-ffmpeg-\(UUID().uuidString)")
                defer { cleanUpPassLogs(passLog) }

                for pass in 1 ... 2 {
                    let invocation = videoCommand(
                        source: source, target: target, output: output,
                        videoKbps: videoKbps, audioKbps: audioKbps, muted: muted,
                        scale: scale, pass: pass, passLog: passLog, ffmpeg: ffmpeg
                    )
                    run.commands.append(invocation.shellCommand)
                    run.absorb(try CommandRunner.run(invocation))
                    if !run.succeeded { return run }
                }

                let produced = BackupManager.fileSize(output)
                if produced <= limit { return run }
                if attempt == 2 { return run }
                try? FileManager.default.removeItem(at: output)
                let ratio = Double(limit) / Double(max(produced, 1))
                videoKbps = max(64, Int(Double(videoKbps) * ratio * 0.95))
            }
        }

        let invocation = videoCommand(
            source: source, target: target, output: output,
            videoKbps: nil, audioKbps: muted ? nil : 128, muted: muted,
            scale: scale, pass: nil, passLog: nil, ffmpeg: ffmpeg
        )
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

    // MARK: - Commands

    private static func videoCommand(
        source: URL, target: String, output: URL,
        videoKbps: Int?, audioKbps: Int?, muted: Bool,
        scale: Int?, pass: Int?, passLog: URL?, ffmpeg: String
    ) -> CommandInvocation {
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i", source.path]
        if let scale { args += ["-vf", "scale=-2:\(scale)"] }

        if target == "webm" {
            args += ["-c:v", "libvpx-vp9"]
            if let videoKbps { args += ["-b:v", "\(videoKbps)k"] } else { args += ["-crf", "32", "-b:v", "0"] }
        } else {
            args += ["-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p"]
            if let videoKbps { args += ["-b:v", "\(videoKbps)k"] } else { args += ["-crf", "23"] }
        }

        if muted {
            args += ["-an"]
        } else if target == "webm" {
            args += ["-c:a", "libopus"]
            if let audioKbps { args += ["-b:a", "\(audioKbps)k"] }
        } else {
            args += ["-c:a", "aac"]
            if let audioKbps { args += ["-b:a", "\(audioKbps)k"] }
        }

        if let pass, let passLog {
            args += ["-pass", "\(pass)", "-passlogfile", passLog.path]
        }
        if pass == 1 {
            args += ["-f", "null", "/dev/null"]
        } else {
            if ["mp4", "mov", "m4v"].contains(target) { args += ["-movflags", "+faststart"] }
            args.append(output.path)
        }
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

    private static func audioCommand(source: URL, target: String, output: URL, ffmpeg: String) -> CommandInvocation {
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i", source.path, "-vn"]
        switch target {
        case "mp3": args += ["-c:a", "libmp3lame", "-b:a", "192k"]
        case "m4a", "aac": args += ["-c:a", "aac", "-b:a", "192k"]
        case "wav": args += ["-c:a", "pcm_s16le"]
        case "flac": args += ["-c:a", "flac"]
        case "ogg": args += ["-c:a", "libopus", "-b:a", "128k", "-f", "ogg"]
        default: break
        }
        args.append(output.path)
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

    // MARK: - Helpers

    private static func probeDuration(_ source: URL, ffmpeg: String) -> Double? {
        let ffprobe = (ffmpeg as NSString).deletingLastPathComponent + "/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffprobe) else { return nil }
        let invocation = CommandInvocation(executable: ffprobe, arguments: [
            "-v", "error", "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1", source.path
        ])
        guard let result = try? CommandRunner.run(invocation, timeout: 30), result.exitCode == 0 else { return nil }
        return Double(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func bitrate(targetBytes: Int64, duration: Double, hasAudio: Bool) -> Int {
        let totalKbps = Double(targetBytes) * 8.0 / duration / 1000.0 * 0.90
        let audio = hasAudio ? (totalKbps > 700 ? 128.0 : 64.0) : 0
        return max(80, Int(totalKbps - audio))
    }

    private static func audioBitrate(videoKbps: Int) -> Int {
        videoKbps > 700 ? 128 : videoKbps > 300 ? 96 : 64
    }

    private static func targetBytes(_ modifiers: [String]) -> Int64? {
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

    private static func scaleHeight(_ modifiers: [String]) -> Int? {
        for modifier in modifiers where modifier.hasSuffix("p") {
            if let value = Int(modifier.dropLast()), (144 ... 4320).contains(value) { return value }
        }
        return nil
    }

    private static func cleanUpPassLogs(_ base: URL) {
        let folder = base.deletingLastPathComponent()
        let prefix = base.lastPathComponent
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// First frame of a video, as a still picture (`clip.mp4` renamed to `clip.jpg`).
    static func stillFrame(source: URL, target: String, output: URL, ffmpeg: String) throws -> EngineRun {
        let invocation = CommandInvocation(executable: ffmpeg, arguments: [
            "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
            "-i", source.path, "-frames:v", "1", "-an", output.path
        ])
        var run = EngineRun()
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }
}
