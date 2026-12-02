import Foundation

/// Audio/video conversions through FFmpeg.
///
/// Modifiers: `mute` (drop the audio track), `5mb` / `500kb` (keep the file under that size),
/// `720p` (scale to that height, width follows proportionally).
struct MediaEngine {
    static let displayName = "FFmpeg"
    static let videoTargets: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi"]
    static let audioTargets: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "aiff"]
    static let supported = videoTargets.union(audioTargets)

    /// Formats with no bitrate to choose: a smaller file means a lossy target.
    static let losslessAudioTargets: Set<String> = ["wav", "flac", "aiff"]

    static func convert(source: URL, target: String, modifiers: [String], output: URL, ffmpeg: String) throws -> EngineRun {
        var run = EngineRun()
        let muted = modifiers.contains("mute")
        let scale = scaleHeight(modifiers)

        if audioTargets.contains(target) {
            if let refusal = audioRefusal(source: source, target: target, modifiers: modifiers, ffmpeg: ffmpeg) {
                run.exitCode = 1
                run.stderr = refusal
                run.message = refusal
                return run
            }
            let invocation = audioCommand(source: source, target: target, modifiers: modifiers,
                                          output: output, ffmpeg: ffmpeg)
            run.commands.append(invocation.shellCommand)
            run.absorb(try CommandRunner.run(invocation))
            return run
        }

        if target == "gif" {
            let invocation = gifCommand(source: source, output: output, scale: scale, ffmpeg: ffmpeg)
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
        if let scale {
            args += ["-vf", "scale=-2:\(scale)"]
        } else if target != "webm" {
            // libx264 with yuv420p refuses odd dimensions, and GIFs are often odd-sized.
            args += ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"]
        }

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

    /// Animated GIF: FFmpeg with an explicit palette, because a plain `-f gif` mutes colours.
    private static func gifCommand(source: URL, output: URL, scale: Int?, ffmpeg: String) -> CommandInvocation {
        var filter = "fps=10"
        if let scale {
            filter += ",scale=-2:\(scale):flags=lanczos"
        } else {
            filter += ",scale=trunc(iw/2)*2:trunc(ih/2)*2:flags=lanczos"
        }
        filter += ",split[a][b];[a]palettegen[p];[b][p]paletteuse"
        let args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                    "-i", source.path, "-vf", filter, "-loop", "0", output.path]
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

    private static func audioCommand(source: URL, target: String, modifiers: [String],
                                     output: URL, ffmpeg: String) -> CommandInvocation {
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i", source.path, "-vn"]
        let bitrate = requestedBitrate(modifiers) ?? (modifiers.contains("min") ? 96 : nil)
        let rate = { (fallback: Int) -> String in bitrate.map { "\($0)k" } ?? "\(fallback)k" }
        switch target {
        case "mp3": args += ["-c:a", "libmp3lame", "-b:a", rate(192)]
        case "m4a", "aac": args += ["-c:a", "aac", "-b:a", rate(192)]
        case "wav": args += ["-c:a", "pcm_s16le"]
        case "flac": args += ["-c:a", "flac"]
        case "aiff": args += ["-c:a", "pcm_s16be"]
        case "ogg": args += ["-c:a", "libopus", "-b:a", rate(128), "-f", "ogg"]
        default: break
        }
        args.append(output.path)
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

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
        let asked = requestedBitrate(modifiers) != nil || modifiers.contains("min")
        guard asked else { return nil }
        if losslessAudioTargets.contains(target) {
            return "\(target.uppercased()) is a lossless format, so a bitrate or +min setting does not apply. Convert to MP3, M4A, AAC or OGG to make the file smaller."
        }
        guard let wanted = requestedBitrate(modifiers),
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
