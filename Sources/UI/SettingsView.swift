import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var login = LaunchAtLoginModel()
    @StateObject private var audit = AuditModel()

    var body: some View {
        // The selected tab lives in AppState, so the app can open a particular tab on
        // purpose (`--settings tools`) instead of always landing on Folders.
        TabView(selection: $state.settingsTab) {
            foldersTab.tabItem { Label("Folders", systemImage: "folder") }.tag(SettingsTab.folders)
            FormatsView().tabItem { Label("Formats", systemImage: "square.grid.2x2") }.tag(SettingsTab.formats)
            ToolsView().tabItem { Label("Tools", systemImage: "wrench.and.screwdriver") }.tag(SettingsTab.tools)
            AboutView().tabItem { Label("About", systemImage: "info.circle") }.tag(SettingsTab.about)
        }
        .frame(width: 620, height: 600)
        .sheet(isPresented: $audit.showing) { AuditSheet(model: audit) }
        .onAppear {
            state.refreshTools()
            login.refresh()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Folders

    private var foldersTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                folderSection
                Divider()
                startupSection
                Divider()
                behaviourSection
            }
            .padding(20)
        }
    }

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
                Button("Check My Folders...") { audit.showing = true }
                    .disabled(state.watchedFolders.isEmpty)
                    .help("Find files whose contents disagree with their extension")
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

    private var startupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("At Login").font(.headline)
            Toggle(isOn: Binding(get: { login.isOn }, set: { login.apply($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open RenameConvert when I log in").font(.callout)
                    Text("The menu bar icon is ready as soon as you log in, so nothing has to be launched by hand. macOS may list it under Login Items, where it can always be switched off.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)

            if let note = login.note {
                Text(note).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var behaviourSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("After Converting").font(.headline)

            Toggle(isOn: $state.keepOriginals) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep original files (don't move them to the Trash)").font(.callout)
                    Text("The original stays next to the converted file as name-original.ext. Add +keep to a single filename to do this while the setting is off.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)

            Toggle(isOn: $state.playSounds) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Play a sound when a conversion finishes").font(.callout)
                    Text("Glass for success, Basso for failure. Turn this off at night or in quiet rooms.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)

            Text("""
            • photo.heic → photo.jpg converts to JPEG.
            • photo.jpg → photo+min.jpg strips metadata and compresses.
            • note.docx → note.pdf converts documents (Word, Markdown, RTF, HTML, EPUB).
            • scan.png → scan+ocr.txt reads the text in the picture.
            • clip.mov → clip+mute+5mb.mp4 removes sound and caps the size.

            “Undo Last” in the menu removes the converted copy and, when the original was moved to
            the Trash, puts it back. Originals are never deleted.
            """)
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Helpers

    private func binding(for url: URL) -> Binding<Bool> {
        Binding(get: { state.isWatched(url) }, set: { state.setWatched(url, $0) })
    }

    private func shortPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Watch This Folder"
        panel.message = "Choose any folder outside your standard ones."
        if panel.runModal() == .OK, let url = panel.url { state.setWatched(url, true) }
    }
}