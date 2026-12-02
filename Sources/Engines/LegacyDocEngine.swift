import Foundation

/// Legacy Word `.doc` files (OLE, pre-2007). Pandoc cannot read them, but macOS ships
/// `textutil`, which can. Everything goes through an RTF stop so the rest of the pipeline
/// (Pandoc, or the macOS text engine for PDF) stays exactly as it is.
struct LegacyDocEngine {
    static let displayName = "macOS textutil"

    static func convert(source: URL, target: String, output: URL, pandoc: String?) throws -> EngineRun {
        var run = EngineRun()
        let rtf = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc-doc-\(UUID().uuidString).rtf")
        defer { try? FileManager.default.removeItem(at: rtf) }

        let toRTF = CommandInvocation(executable: "/usr/bin/textutil",
                                      arguments: ["-convert", "rtf", "-output", rtf.path, source.path])
        run.commands.append(toRTF.shellCommand)
        run.absorb(try CommandRunner.run(toRTF))
        guard run.exitCode == 0 else {
            run.stderr += "macOS textutil could not read \(source.lastPathComponent). It may not be a Word document."
            return run
        }

        if target == "pdf" {
            let printed = try RichTextPDFEngine.convert(source: rtf, output: output)
            run.commands += printed.commands
            run.exitCode = printed.exitCode
            if !printed.stderr.isEmpty { run.stderr += printed.stderr }
            return run
        }

        guard let pandoc else {
            run.exitCode = 1
            run.stderr = "Converting a .doc file needs Pandoc. Install it with: brew install pandoc"
            return run
        }
        let converted = try DocumentEngine.convert(source: rtf, target: target, modifiers: [],
                                                   output: output, pandoc: pandoc)
        run.commands += converted.commands
        run.exitCode = converted.exitCode
        if !converted.stderr.isEmpty { run.stderr += converted.stderr }
        return run
    }
}
