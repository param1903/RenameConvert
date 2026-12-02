import AppKit
import SwiftUI

/// "Convert a File..." — for files whose *name* already looks right but whose bytes are wrong
/// (a TIFF saved as `.pdf`, a PNG called `.jpg`). It runs the same router the watcher uses,
/// so there is no second conversion path to keep in sync.
struct ConvertFileButton: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        Button {
            pick()
        } label: {
            Label("Convert a File...", systemImage: "doc.badge.arrow.up")
        }
        .help("Pick a file: if its contents disagree with its extension, it is converted")
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Convert"
        panel.message = "Choose a file whose contents disagree with its name."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.convertPicked(url)
    }
}
