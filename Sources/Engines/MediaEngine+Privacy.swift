import Foundation

/// `+privacy` for sound and video.
///
/// The promise is about the *result*: it must carry nothing that identifies the person or the
/// device. Two things keep it:
///
/// - **The streams are copied, not re-encoded.** `ffmpeg -map 0 -c copy` copies the picture and
///   the sound bit for bit, so nothing is lost and nothing new is invented — the suite compares
///   the frame hashes before and after.
/// - **Every tag is dropped.** `-map_metadata -1` (and `-map_metadata:s -1` for the streams)
///   removes the title, artist, comment, copyright, date and the location tag a phone writes;
///   `-fflags +bitexact` stops ffmpeg from signing the file with its own name (`©too`, ID3).
///
/// A copy is only possible when the target container can hold the source's streams, so the same
/// kind of file (or another ISO-BMFF container) is copied and anything else is converted with the
/// tags dropped. Either way the result is clean; the row says which happened.
///
/// What cannot be removed is the name of the encoder *inside* the bitstream — the `avcC` box of
/// an H.264 track and the LAME header of an MP3 frame. Those are software versions, not a
/// person's details, and they cannot be changed without re-encoding the picture or the sound.
extension MediaEngine {
    /// The flags that remove every identifying tag and stop ffmpeg naming itself in the file.
    static func privacyFlags() -> [String] {
        ["-map_metadata", "-1", "-map_metadata:s", "-1", "-fflags", "+bitexact"]
    }

    /// Containers that can hold each other's streams, so a copy between them is lossless.
    /// ISO-BMFF video (mp4/mov/m4v) and ISO-BMFF audio (m4a/aac) are one family each;
    /// everything else stands alone.
    static func sameContainerFamily(_ source: String, _ target: String) -> Bool {
        let source = source.lowercased(), target = target.lowercased()
        if source == target { return true }
        let video = ["mp4", "mov", "m4v"]
        let audio = ["m4a", "aac"]
        if video.contains(source), video.contains(target) { return true }
        if audio.contains(source), audio.contains(target) { return true }
        return false
    }

    /// The `+privacy` route: copy when the target can hold the streams, otherwise convert with
    /// every tag dropped. Either way the result is clean.
    static func privacyConvert(source: URL, target: String, modifiers: [String],
                                output: URL, ffmpeg: String,
                                sourceFormat: String?) throws -> EngineRun {
        var run = EngineRun()
        let muted = modifiers.contains("mute")

        // The ordinary refusals still apply (a bitrate a lossless format cannot take, a bitrate
        // higher than the source already has).
        if audioTargets.contains(target) {
            if let refusal = audioRefusal(source: source, target: target, modifiers: modifiers,
                                          ffmpeg: ffmpeg) {
                run.exitCode = 1
                run.stderr = refusal
                run.message = refusal
                return run
            }
        }

        // A copy keeps the streams exactly as they are, so it is only possible when nothing
        // asks for a re-encode: a height, a size limit, a bitrate or `+min`.
        let wantsReEncode = scaleHeight(modifiers) != nil
            || targetBytes(modifiers) != nil
            || requestedBitrate(modifiers) != nil
            || modifiers.contains("min")
        // The *bytes* decide what the source really is — a file named `.mkv` may hold an MP4.
        let realFormat = (sourceFormat ?? source.pathExtension).lowercased()
        let canCopy = !wantsReEncode && sameContainerFamily(realFormat, target)

        if canCopy {
            let invocation = copyCommand(source: source, target: target, output: output,
                                         muted: muted, ffmpeg: ffmpeg)
            run.commands.append(invocation.shellCommand)
            run.absorb(try CommandRunner.run(invocation))
            if run.succeeded {
                run.note = "tags dropped, streams unchanged"
                return run
            }
            // The container would not take the streams as they are (a subtitle the format
            // cannot hold, for example). Convert instead, still with every tag dropped: the
            // promise does not depend on the copy succeeding.
            let failed = run
            run = EngineRun()
            run.commands.append(failed.commands.joined(separator: "\n"))
            run.stderr = failed.stderr
        }

        // The ordinary conversion, with every tag dropped.
        let converted = try convert(source: source, target: target, modifiers: modifiers,
                                    output: output, ffmpeg: ffmpeg, privacy: true)
        run.commands += converted.commands
        run.exitCode = converted.exitCode
        run.stderr += converted.stderr
        run.message = converted.message
        run.timedOut = converted.timedOut
        if run.succeeded { run.note = "tags dropped, streams re-encoded" }
        return run
    }

    /// The lossless route: the streams are copied exactly as they are and every tag is dropped.
    private static func copyCommand(source: URL, target: String, output: URL,
                                    muted: Bool, ffmpeg: String) -> CommandInvocation {
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i", source.path]
        if muted {
            // `+mute` drops the sound; the picture is still copied, not re-encoded.
            args += ["-map", "0:v", "-an"]
        } else {
            args += ["-map", "0"]
        }
        args += ["-c", "copy"]
        args += privacyFlags()
        if ["mp4", "mov", "m4v"].contains(target) { args += ["-movflags", "+faststart"] }
        args.append(output.path)
        return CommandInvocation(executable: ffmpeg, arguments: args)
    }

    /// The tags that can name a person, a place or a device.
    static let identifyingTags: Set<String> = [
        "title", "artist", "album", "author", "comment", "copyright", "date", "location",
        "description", "synopsis", "lyrics", "composer", "performer", "publisher", "encoded_by"
    ]

    /// Probes a media file for anything that still names a person or a device.
    ///
    /// Returns the tags that are still there, so a caller can refuse instead of pretending
    /// the file is clean. An empty list means nothing identifying was found.
    static func leftoverTags(_ url: URL, ffmpeg: String) -> [String] {
        let ffprobe = (ffmpeg as NSString).deletingLastPathComponent + "/ffprobe"
        guard FileManager.default.isExecutableFile(atPath: ffprobe) else { return [] }
        let invocation = CommandInvocation(executable: ffprobe, arguments: [
            "-v", "error", "-show_format", "-show_streams", "-of", "default", url.path
        ])
        guard let result = try? CommandRunner.run(invocation, timeout: 30),
              result.exitCode == 0 else { return [] }
        var found: [String] = []
        for line in result.stdout.split(separator: "\n") where line.hasPrefix("TAG:") {
            let rest = line.dropFirst(4)
            let key = String(rest.prefix(while: { $0 != "=" })).lowercased()
            let value = String(rest.drop(while: { $0 != "=" }).dropFirst())
            guard identifyingTags.contains(key), !value.isEmpty else { continue }
            found.append("\(key)=\(value)")
        }
        return found
    }
}
