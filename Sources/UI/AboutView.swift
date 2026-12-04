import AppKit
import SwiftUI

/// The About tab: what the app is, where it works, and what it depends on.
struct AboutView: View {
    @EnvironmentObject private var state: AppState

    private var appIcon: NSImage? {
        NSImage(named: NSImage.applicationIconName)
            ?? StatusItemController.menuBarIcon()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let icon = appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 88, height: 88)
                        .padding(.top, 8)
                }

                Text("RenameConvert").font(.title2.weight(.semibold))
                Text(AppInfo.version)
                    .font(.caption).foregroundStyle(.secondary)

                Text("Rename a file and it converts itself.\nRename a camera photo to holiday.jpg and it becomes a real JPEG; the original goes to the Trash, never away.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)

                Divider().padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 8) {
                    factRow("Watching", folderSummary)
                    factRow("Tools", toolSummary)
                    factRow("Speech", speechSummary)
                    factRow("Originals", state.keepOriginals
                        ? "Kept next to the converted file, under its clean name"
                        : "Moved to the Trash, renamed “-original”")
                    factRow("System", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
                }
                .padding(.horizontal, 4)

                Divider().padding(.vertical, 4)

                Text("Idea, requirements and testing: Param.\nBuilt with OpenCode, SwiftUI and free open-source tools.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        state.copyErrorLog()
                    } label: {
                        Label("Copy Diagnostics", systemImage: "doc.on.doc")
                    }
                    Button {
                        NSApp.terminate(nil)
                    } label: {
                        Label("Quit RenameConvert", systemImage: "power")
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(20)
        }
    }

    private func factRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.caption).foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var folderSummary: String {
        guard !state.watchedFolders.isEmpty else { return "No folder selected" }
        return state.watchedFolders.map(\.lastPathComponent).joined(separator: ", ")
    }

    private var toolSummary: String {
        let missing = state.tools.filter { !$0.isAvailable }.map { $0.tool.displayName }
        return missing.isEmpty ? "All installed" : "Missing: " + missing.joined(separator: ", ")
    }

    /// Whether a recording may become text. A status, not a count of what is missing —
    /// the permission is the user's to give, so it is reported, never listed as a fault.
    private var speechSummary: String {
        switch SpeechEngine.authorizationStatus {
        case .authorized: return "Allowed — a recording can become text"
        case .denied: return "Refused — change it in Settings → Tools"
        case .restricted: return "Not allowed on this Mac"
        default: return "Not asked yet — allow it in Settings → Tools"
        }
    }
}