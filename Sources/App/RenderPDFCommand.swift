import Foundation

/// Hidden CLI entry used by `RichTextPDFEngine`: printing happens in its own process, so a long
/// document never blocks the menu bar app's main thread.
enum RenderPDFCommand {
    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count >= 2 else {
            FileHandle.standardError.write(Data("usage: RenameConvert --render-pdf <document> <out.pdf>\n".utf8))
            return 2
        }
        do {
            try RichTextPDFEngine.render(
                source: URL(fileURLWithPath: arguments[0]),
                output: URL(fileURLWithPath: arguments[1])
            )
            return 0
        } catch {
            FileHandle.standardError.write(Data("✗ \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}
