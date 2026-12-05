import Foundation

/// Renaming inside the ISO-BMFF video family (`mp4` / `mov` / `m4v`) is a container change, not
/// a picture change: the streams are copied bit for bit and the muxer writes the brand the new
/// name asks for. This is what turns `.mov` → `.mp4` into a real MP4 — QuickTime bytes used to
/// stay QuickTime bytes under an `.mp4` name.
///
/// `-c copy` is the whole trick: no quality is lost and an ordinary movie takes well under a
/// second. Timecode/data tracks and attachments the target cannot hold are left behind; the
/// picture, the sound and subtitles are kept.
extension MediaEngine {
    /// The video containers this app can rewrite without re-encoding.
    static let isoBMFFVideo: Set<String> = ["mp4", "mov", "m4v"]

    static func remux(source: URL, target: String, output: URL, ffmpeg: String) throws -> EngineRun {
        var run = EngineRun()
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i", source.path]
        // Explicit stream maps: `-map 0` also drags in data tracks and attachments, which makes
        // the MP4 muxer refuse the file (measured: a timecode track fails the whole remux).
        args += ["-map", "0:v?", "-map", "0:a?", "-map", "0:s?", "-c", "copy"]
        if isoBMFFVideo.contains(target) { args += ["-movflags", "+faststart"] }
        args.append(output.path)

        let invocation = CommandInvocation(executable: ffmpeg, arguments: args)
        run.commands.append(invocation.shellCommand)
        run.absorb(try CommandRunner.run(invocation))
        guard run.succeeded else {
            run.message = "These streams cannot be put into an .\(target) file without re-encoding (ProRes video or PCM audio, for example). Add a modifier such as +720p to re-encode, or keep the .mov name. Nothing was changed."
            return run
        }
        // Prove the container really changed: a copy that still says QuickTime is not an MP4.
        if let actual = FileSignature.detect(output), actual != target {
            run.exitCode = 1
            run.message = "The streams were copied but the result is still a \(actual.uppercased()) file, not a real .\(target). Nothing was changed."
        }
        return run
    }
}
