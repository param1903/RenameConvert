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
                toolSection
                Divider()
                behaviourSection
            }
            .padding(20)
        }
        .frame(width: 520, height: 560)
        .onAppear {
            state.refreshTools()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Watched folder

    private var folderSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Watched Folder").font(.headline)
            Text(state.watchedFolder.path)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .lineLimit(2)
            HStack(spacing: 8) {
                Button("Choose Folder…") { chooseFolder() }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([state.watchedFolder])
                }
                Spacer()
            }
            if let error = state.watcherError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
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
                        Text(info.path ?? "Not found")
                            .font(.caption2.monospaced())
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
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Missing: \(missingFormulas.replacingOccurrences(of: "brew install ", with: ""))")
                        .font(.caption)
                        .foregroundStyle(.red)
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
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = feedback.message {
                Text(message).font(.caption2).foregroundStyle(.green)
            }
        }
    }

    // MARK: - Behaviour

    private var behaviourSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How It Works").font(.headline)
            Text("""
            Rename a file in the watched folder and RenameConvert converts it automatically:
            • photo.heic → photo.jpg converts to JPEG.
            • photo.jpg → photo+min.jpg strips metadata and compresses.
            • photo.jpg → photo+80.jpg uses quality 80.

            The original is always moved to the Trash, never deleted. “Undo Last” in the menu
            restores it and trashes the converted copy.

            If a folder prompt appears, allow access in System Settings → Privacy & Security →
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

    // MARK: - Helpers

    private var missingFormulas: String {
        state.tools.filter { !$0.isAvailable }.map { $0.tool.brewFormula }.joined(separator: " ")
    }

    private var missingFormulaCommand: String {
        missingFormulas.isEmpty ? "" : "brew install \(missingFormulas)"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = state.watchedFolder
        panel.prompt = "Watch This Folder"
        panel.message = "Choose the folder where renaming a file should trigger a conversion."
        if panel.runModal() == .OK, let url = panel.url {
            state.changeFolder(to: url)
        }
    }
}
