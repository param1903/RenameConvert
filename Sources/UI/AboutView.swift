import AppKit
import SwiftUI

/// Manual update check against the public GitHub releases — only when the button is
/// pressed, never on launch. No Sparkle and no background phone-home: one request to the
/// GitHub API, and the answer is shown (and the release page offered) in the About tab.
final class UpdateChecker: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, url: String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    func check() {
        if case .checking = state { return }
        state = .checking
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/param1903/RenameConvert/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.state = .failed("Couldn't check for updates: \(error.localizedDescription)")
                    return
                }
                guard let data,
                      let parsed = try? JSONDecoder().decode(LatestRelease.self, from: data) else {
                    self.state = .failed("Couldn't check for updates — GitHub's answer made no sense.")
                    return
                }
                let latest = parsed.tagName.hasPrefix("v") ? String(parsed.tagName.dropFirst()) : parsed.tagName
                self.state = Self.isNewer(latest, than: AppInfo.version)
                    ? .available(version: latest, url: parsed.htmlURL)
                    : .upToDate
            }
        }.resume()
    }

    private struct LatestRelease: Decodable {
        let tagName: String
        let htmlURL: String

        enum CodingKeys: String, CodingKey { case tagName = "tag_name", htmlURL = "html_url" }
    }

    /// Dotted-number comparison ("0.12.10" > "0.12.9"); missing components count as zero.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let left = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let right = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0 ..< max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}

/// The About tab: what the app is, where it works, and what it depends on.
struct AboutView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var updates = UpdateChecker()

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

                updateSection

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

    @ViewBuilder
    private var updateSection: some View {
        switch updates.state {
        case .idle:
            Button("Check for Updates") { updates.check() }
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking GitHub for the latest release…")
            }
            .font(.caption).foregroundStyle(.secondary)
        case .upToDate:
            HStack(spacing: 8) {
                Text("You're up to date (v\(AppInfo.version)).")
                Button("Check Again") { updates.check() }.buttonStyle(.link)
            }
            .font(.caption).foregroundStyle(.secondary)
        case .available(let version, let url):
            HStack(spacing: 8) {
                Text("Version \(version) is available.")
                Button("Open Release Page") {
                    if let target = URL(string: url) { NSWorkspace.shared.open(target) }
                }
                Button("Check Again") { updates.check() }.buttonStyle(.link)
            }
            .font(.caption)
        case .failed(let message):
            HStack(spacing: 8) {
                Text(message).foregroundStyle(.orange)
                Button("Try Again") { updates.check() }.buttonStyle(.link)
            }
            .font(.caption)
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