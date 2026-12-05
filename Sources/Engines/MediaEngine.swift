import Foundation

/// Audio/video conversions through FFmpeg.
///
/// Modifiers: `mute` (drop the audio track), `5mb` / `500kb` (keep the file under that size),
/// `720p` (scale to that height, width follows proportionally).
struct MediaEngine {
    static let displayName = "FFmpeg"
    static let videoTargets: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi"]
    static let audioTargets: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "aiff", "opus"]
    static let supported = videoTargets.union(audioTargets)

    /// Formats FFmpeg can *read* that this app never writes: old Windows/Flash files, TV
    /// recordings and Opus. They can only ever be sources.
    static let readableVideo: Set<String> = ["wmv", "flv", "ts", "m2ts"]
    static let readable = supported.union(readableVideo)

    /// Formats with no bitrate to choose: a smaller file means a lossy target.
    static let losslessAudioTargets: Set<String> = ["wav", "flac", "aiff"]

    /// Below this, `+min` refuses instead of producing a video too soft to watch. A deliberate
    /// starting point, tuned on real files rather than lowered silently.
    static let minVideoKbps = 120

    /// Picture formats FFmpeg can write straight from a video frame.
    static let ffmpegStillFormats: Set<String> = ["jpg", "png", "tiff", "bmp"]

    static func convert(source: URL, target: String, modifiers: [String], output: URL, ffmpeg: String,
                        sourceFormat: String? = nil) throws -> EngineRun {
        // `+privacy` has its own route: it copies the streams when the target can hold them and
        // falls back to an ordinary conversion with every tag dropped.
        if modifiers.contains("privacy") {
            return try privacyConvert(source: source, target: target, modifiers: modifiers,
                                      output: output, ffmpeg: ffmpeg, sourceFormat: sourceFormat)
        }
        return try convert(source: source, target: target, modifiers: modifiers,
                           output: output, ffmpeg: ffmpeg, privacy: false)
    }

    static func convert(source: URL, target: String, modifiers: [String], output: URL,
                        ffmpeg: String, privacy: Bool) throws -> EngineRun {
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
            // A size promise on an audio file (`song+1mb.mp3`) has to be kept. The bitrate that
            // fits is worked out from the length of the recording, and lowered if the result is
            // still too big — the same three attempts the video path makes.
            if let limit = targetBytes(modifiers),
               let duration = probeDuration(source, ffmpeg: ffmpeg), duration > 1 {
                var kbps = audioBitrate(targetBytes: limit, duration: duration)
                for attempt in 0 ..< 3 {
                    let invocation = audioCommand(source: source, target: target, modifiers: modifiers,
                                                  output: output, ffmpeg: ffmpeg, privacy: privacy,
                                                  bitrateOverride: kbps)
                    run.commands.append(invocation.shellCommand)
                    run.absorb(try CommandRunner.run(invocation))
                    if !run.succeeded { return run }
                    let produced = BackupManager.fileSize(output)
                    if produced <= limit { return run }
                    if attempt == 2 { break }
                    try? FileManager.default.removeItem(at: output)
                    let ratio = Double(limit) / Double(max(produced, 1))
                    kbps = max(16, Int(Double(kbps) * ratio * 0.95))
                }
                // Still too big: say so plainly instead of reporting a promise it cannot keep.
                let produced = BackupManager.fileSize(output)
                if produced > limit {
                    run.exitCode = 1
                    let message = "Even at the lowest bitrate this recording is \(BackupManager.humanSize(produced)) — larger than the \(BackupManager.humanSize(limit)) you asked for. Nothing was changed."
                    run.stderr = message
                    run.message = message
                }
                return run
            }
            // `+min` with no size limit: one rung down the ladder, then prove it really shrank.
            if modifiers.contains("min"), requestedBitrate(modifiers) == nil,
               targetBytes(modifiers) == nil {
                return try minAudioConvert(source: source, target: target, modifiers: modifiers,
                                           output: output, ffmpeg: ffmpeg, privacy: privacy)
            }
            let invocation = audioCommand(source: source, target: target, modifiers: modifiers,
                                          output: output, ffmpeg: ffmpeg, privacy: privacy)
            run.commands.append(invocation.shellCommand)
            run.absorb(try CommandRunner.run(invocation))
            return run
        }

        // Scaling up cannot add detail. Refuse by default, and say how to override.
        if let scale, !modifiers.contains("force"),
           let height = videoHeight(source, ffmpeg: ffmpeg), scale > height {
            let message = "This video is \(height)p. Scaling up to \(scale)p cannot add detail. If you need a \(scale)p file for a device, add +force to the name, e.g. clip+\(scale)p+force.mp4."
            run.exitCode = 1
            run.stderr = message
            run.message = message
            return run
        }

        if target == "gif" {
            let invocation = gifCommand(source: source, output: output, scale: scale, ffmpeg: ffmpeg,
                                        privacy: privacy)
            run.commands.append(invocation.shellCommand)
            run.absorb(try CommandRunner.run(invocation))
            return run
        }

        // A size promise: an explicit `+5mb`, or `+min` = "at most half of what this file is now".
        // The promise is verified in bytes — a re-encode that misses it is a failure, not a
        // success with a bigger file.
        let explicitLimit = targetBytes(modifiers)
        let minLimit = explicitLimit == nil && modifiers.contains("min")
            ? max(1, BackupManager.fileSize(source) / 2) : nil
        if let limit = explicitLimit ?? minLimit {
            guard let duration = probeDuration(source, ffmpeg: ffmpeg), duration > 1 else {
                let message = minLimit != nil
                    ? "This video is too short to measure a reliable half-size target. Nothing was changed — use +720p instead."
                    : "RenameConvert could not measure this video, so it cannot keep it under \(BackupManager.humanSize(limit)). Nothing was changed."
                run.exitCode = 1
                run.stderr = message
                run.message = message
                return run
            }
            // Reserve audio bits only when the source really has a sound track.
            let hasAudio = !muted && hasAudioStream(source, ffmpeg: ffmpeg)
            let rawKbps = rawBitrate(targetBytes: limit, duration: duration, hasAudio: hasAudio)
            if minLimit != nil, rawKbps < minVideoKbps {
                let message = "This video is already small (\(BackupManager.humanSize(BackupManager.fileSize(source)))). Halving it would leave about \(rawKbps) kbps for the picture, which is too low to look right. Nothing was changed — use +5mb or +720p instead."
                run.exitCode = 1
                run.stderr = message
                run.message = message
                return run
            }
            var videoKbps = bitrate(targetBytes: limit, duration: duration, hasAudio: hasAudio)
            for attempt in 0 ..< 3 {
                let audioKbps = muted ? nil : audioBitrate(videoKbps: videoKbps)
                let passLog = FileManager.default.temporaryDirectory
                    .appendingPathComponent("rc-ffmpeg-\(UUID().uuidString)")
                defer { cleanUpPassLogs(passLog) }

                for pass in 1 ... 2 {
                    let invocation = videoCommand(
                        source: source, target: target, output: output,
                        videoKbps: videoKbps, audioKbps: audioKbps, muted: muted,
                        scale: scale, pass: pass, passLog: passLog, ffmpeg: ffmpeg,
                        privacy: privacy
                    )
                    run.commands.append(invocation.shellCommand)
                    run.absorb(try CommandRunner.run(invocation))
                    if !run.succeeded { return run }
                }

                let produced = BackupManager.fileSize(output)
                if produced <= limit { return run }
                if attempt == 2 { break }
                try? FileManager.default.removeItem(at: output)
                let ratio = Double(limit) / Double(max(produced, 1))
                videoKbps = max(64, Int(Double(videoKbps) * ratio * 0.95))
            }
            let produced = BackupManager.fileSize(output)
            if produced > limit {
                let message = "Even at the lowest bitrate this video is \(BackupManager.humanSize(produced)) — larger than the \(BackupManager.humanSize(limit)) target. Nothing was changed."
                run.exitCode = 1
                run.stderr = message
                run.message = message
            }
            return run
        }

        let invocation = videoCommand(
            source: source, target: target, output: output,
            videoKbps: nil, audioKbps: muted ? nil : 128, muted: muted,
            scale: scale, pass: nil, passLog: nil, ffmpeg: ffmpeg, privacy: privacy
        )
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        return run
    }

    /// `+min` for audio: one rung down the ladder, verified in bytes, with one more try when the
    /// first result did not shrink (a VBR file or a heavy container can defeat the estimate).
    private static func minAudioConvert(source: URL, target: String, modifiers: [String], output: URL,
                                        ffmpeg: String, privacy: Bool) throws -> EngineRun {
        var run = EngineRun()
        let sourceBytes = BackupManager.fileSize(source)
        let duration = probeDuration(source, ffmpeg: ffmpeg)
        let channels = audioChannels(source, ffmpeg: ffmpeg) ?? 2
        // The bytes decide what the source is: a video's size is mostly picture, so it must not
        // be used as an audio bitrate.
        let sourceKbps = audioSourceKbps(source: source, detected: FileSignature.detect(source),
                                         bytes: sourceBytes, duration: duration, ffmpeg: ffmpeg)
        guard let sourceKbps,
              let first = minLadderTarget(sourceKbps: sourceKbps, channels: channels) else {
            let message = minRefusal(sourceKbps: sourceKbps, channels: channels)
            run.exitCode = 1
            run.stderr = message
            run.message = message
            return run
        }

        var candidates = [first]
        if let next = nextLowerLadder(first, channels: channels) { candidates.append(next) }
        for candidate in candidates {
            try? FileManager.default.removeItem(at: output)
            let invocation = audioCommand(source: source, target: target, modifiers: modifiers,
                                          output: output, ffmpeg: ffmpeg, privacy: privacy,
                                          bitrateOverride: candidate)
            run.commands.append(invocation.shellCommand)
            run.absorb(try CommandRunner.run(invocation))
            guard run.succeeded else { return run }
            if BackupManager.fileSize(output) < sourceBytes {
                run.note = "\(candidate) kbps"
                return run
            }
        }

        let message = "Even at \(candidates.last ?? first) kbps this recording did not come out smaller than \(BackupManager.humanSize(sourceBytes)). Nothing was changed."
        run.exitCode = 1
        run.stderr = message
        run.message = message
        return run
    }

    // MARK: - Commands

    private static func videoCommand(
        source: URL, target: String, output: URL,
        videoKbps: Int?, audioKbps: Int?, muted: Bool,
        scale: Int?, pass: Int?, passLog: URL?, ffmpeg: String,
        privacy: Bool = false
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
            // VP9 wants a full-range pixel format; a paletted GIF or a 16-bit PSD
            // would otherwise be refused by the encoder.
            args += ["-pix_fmt", "yuv420p"]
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
            if privacy { args += MediaEngine.privacyFlags() }
            args.append(output.path)
        }
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

    /// Animated GIF: FFmpeg with an explicit palette, because a plain `-f gif` mutes colours.
    private static func gifCommand(source: URL, output: URL, scale: Int?, ffmpeg: String,
                                   privacy: Bool = false) -> CommandInvocation {
        var filter = "fps=10"
        if let scale {
            filter += ",scale=-2:\(scale):flags=lanczos"
        } else {
            filter += ",scale=trunc(iw/2)*2:trunc(ih/2)*2:flags=lanczos"
        }
        filter += ",split[a][b];[a]palettegen[p];[b][p]paletteuse"
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                    "-i", source.path, "-vf", filter, "-loop", "0"]
        if privacy { args += MediaEngine.privacyFlags() }
        args.append(output.path)
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

    private static func audioCommand(source: URL, target: String, modifiers: [String],
                                     output: URL, ffmpeg: String,
                                     privacy: Bool = false,
                                     bitrateOverride: Int? = nil) -> CommandInvocation {
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i", source.path, "-vn"]
        // A size limit or `+min` passes an explicit rate; otherwise the name may ask for one.
        // `+min` without a rate is resolved against the source in `convert` before reaching here.
        let bitrate = bitrateOverride ?? requestedBitrate(modifiers)
        let rate = { (fallback: Int) -> String in bitrate.map { "\($0)k" } ?? "\(fallback)k" }
        switch target {
        case "mp3": args += ["-c:a", "libmp3lame", "-b:a", rate(192)]
        case "m4a", "aac": args += ["-c:a", "aac", "-b:a", rate(192)]
        case "wav": args += ["-c:a", "pcm_s16le"]
        case "flac": args += ["-c:a", "flac"]
        case "aiff": args += ["-c:a", "pcm_s16be"]
        case "ogg", "opus": args += ["-c:a", "libopus", "-b:a", rate(128), "-f", "ogg"]
        default: break
        }
        if privacy { args += MediaEngine.privacyFlags() }
        args.append(output.path)
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

    /// First frame of a video, as a still picture (`clip.mp4` renamed to `clip.jpg`).
    ///
    /// FFmpeg can write JPEG, PNG, TIFF and BMP, but it has no muxer for WebP, HEIC or ICO.
    /// For those the frame is taken as a PNG and handed to ImageMagick, which writes all of
    /// them — so a video really can become a .heic or a .webp.
    static func stillFrame(source: URL, target: String, output: URL, ffmpeg: String,
                           magick: String? = nil) throws -> EngineRun {
        var run = EngineRun()
        guard !ffmpegStillFormats.contains(target) else {
            let invocation = CommandInvocation(executable: ffmpeg, arguments: [
                "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
                "-i", source.path, "-frames:v", "1", "-an", output.path
            ])
            run.commands.append(invocation.shellCommand)
            run.absorb(try CommandRunner.run(invocation))
            return run
        }

        guard let magick else {
            run.exitCode = 1
            let message = "Turning a video into a .\(target) file needs ImageMagick: brew install imagemagick"
            run.stderr = message
            run.message = message
            return run
        }

        // Frame first, then let ImageMagick write the picture format.
        let frame = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-frame-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: frame) }
        let grab = CommandInvocation(executable: ffmpeg, arguments: [
            "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
            "-i", source.path, "-frames:v", "1", "-an", frame.path
        ])
        run.commands.append(grab.shellCommand)
        run.absorb(try CommandRunner.run(grab))
        guard run.succeeded else { return run }

        let convert = CommandInvocation(executable: magick, arguments: [
            frame.path, "-auto-orient", output.path
        ])
        run.commands.append(convert.shellCommand)
        run.absorb(try CommandRunner.run(convert))
        return run
    }
}
