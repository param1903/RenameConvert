import AppKit
import SwiftUI

/// Plain ObservableObject instead of @State: Xcode Command Line Tools do not ship the
/// SwiftUIMacros plugin, so the @State macro cannot compile here.
private final class SettingsFeedback: ObservableObject {
    @Published var message: String?
}

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var feedback = SettingsFeedback()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                folderSection
                Divider()
                behaviourSection
                Divider()
                toolSection
            }
            .padding(20)
        }
        .frame(width: 540, height: 620)
        .onAppear {
            state.refreshTools()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Watched folders

    private var folderSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Watched Folders").font(.headline)
            Text("Tick every folder where renaming a file should convert it. All ticked folders run at once.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            ForEach(state.folderEntries) { entry in
                Toggle(isOn: binding(for: entry.url)) {
                    HStack(spacing: 6) {
                        Text(entry.name).font(.callout)
                        if !entry.exists {
                            Text("missing").font(.caption2).foregroundStyle(.red)
                        }
                        Spacer()
                        Text(shortPath(entry.url)).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(!entry.exists && !state.isWatched(entry.url))
            }

            HStack(spacing: 8) {
                Button("Other Folder...") { chooseFolder() }
                if !state.watchedFolders.isEmpty {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(state.watchedFolders) }
                }
                Spacer()
            }
            .controlSize(.small)

            if state.watchedFolders.isEmpty {
                Text("No folder selected — nothing is being watched.").font(.caption).foregroundStyle(.orange)
            }
            if let error = state.watcherError {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Behaviour

    private var behaviourSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("After Converting").font(.headline)

            Toggle(isOn: $state.keepOriginals) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep original files (don't move them to the Trash)").font(.callout)
                    Text("The original stays next to the converted file as name-original.ext. Add +keep to a single filename to do this when the setting is off.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)

            Text("""
            • photo.heic → photo.jpg converts to JPEG.
            • photo.jpg → photo+min.jpg strips metadata and compresses.
            • note.docx → note.pdf / note.md converts documents.
            • scan.png → scan+ocr.txt reads the text in the picture.
            • clip.mov → clip+mute+5mb.mp4 removes sound and caps the size.

            “Undo Last” in the menu removes the converted copy and, when the original was moved to
            the Trash, puts it back. Originals are never deleted.

            If macOS asks for folder access, allow it in System Settings → Privacy & Security →
            Files and Folders. Keeping the app in /Applications keeps that permission stable.
            """)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button("Open Files and Folders privacy settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.small)
        }
    }

    // MARK: - Tool health

    private var toolSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tool Health").font(.headline)
                Spacer()
                Button("Re-check") { state.refreshTools() }
                    .controlSize(.small)
            }

            ForEach(state.tools) { info in
                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(info.isAvailable ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(info.tool.displayName).font(.callout)
                        Text(info.path ?? "Not found").font(.caption2.monospaced())
                            .foregroundStyle(info.isAvailable ? Color.secondary : Color.red)
                        if let version = info.version {
                            Text(version).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    Spacer()
                }
            }

            if missingFormulas.isEmpty {
                Label("All three tools are installed.", systemImage: "checkmark.seal.fill")
                    .font(.caption).foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Missing: \(missingFormulas.replacingOccurrences(of: "brew install ", with: ""))")
                        .font(.caption).foregroundStyle(.red)
                    HStack(spacing: 8) {
                        Button("Copy brew install command") {
                            state.copy(missingFormulaCommand)
                            feedback.message = "Command copied to the clipboard."
                        }
                        Button("Open Homebrew site") {
                            if let url = URL(string: "https://brew.sh") { NSWorkspace.shared.open(url) }
                        }
                        Spacer()
                    }
                    Text(missingFormulaCommand)
                        .font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
                }
            }

            if let message = feedback.message {
                Text(message).font(.caption2).foregroundStyle(.green)
            }
        }
    }

    // MARK: - Helpers

    private func binding(for url: URL) -> Binding<Bool> {
        Binding(get: { state.isWatched(url) }, set: { state.setWatched(url, $0) })
    }

    private func shortPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private var missingFormulas: String {
        state.tools.filter { !$0.isAvailable }.map { $0.tool.brewFormula }.joined(separator: " ")
    }

    private var missingFormulaCommand: String { missingFormulas.isEmpty ? "" : "brew install \(missingFormulas)" }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Watch This Folder"
        panel.message = "Choose any folder outside your standard ones."
        if panel.runModal() == .OK, let url = panel.url {
            state.setWatched(url, true)
        }
    }
}
