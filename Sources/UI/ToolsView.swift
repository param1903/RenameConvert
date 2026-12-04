import AppKit
import SwiftUI

/// Plain ObservableObject instead of @State: Xcode Command Line Tools do not ship the
/// SwiftUIMacros plugin, so the @State macro cannot compile here.
private final class ToolFeedback: ObservableObject {
    @Published var message: String?
}

/// The Tools tab: health of the six command-line tools, plus one-click downloads.
struct ToolsView: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var installer = ToolInstaller()
    @StateObject private var feedback = ToolFeedback()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Conversion Tools").font(.headline)
                Text("Six free command-line tools handle the heavy formats; macOS supplies the PDF, OCR and speech engines. This list is checked every time you open it — anything Missing can be downloaded here.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(state.tools) { info in
                        toolRow(info)
                        if info.id != state.tools.last?.id { Divider() }
                    }
                }

                installStatus
                if !ToolInstaller.hasHomebrew { homebrewNotice }

                Divider()
                builtInSection

                Divider()

                HStack(spacing: 8) {
                    Button("Check again") {
                        installer.clear()
                        state.refreshTools()
                    }
                    if !missingFormulas.isEmpty {
                        Button("Copy brew command") {
                            state.copy("brew install \(missingFormulas)")
                            feedback.message = "Command copied — paste it into Terminal if you prefer."
                        }
                    }
                    Spacer()
                }
                .controlSize(.small)

                if let message = feedback.message {
                    Text(message).font(.caption2).foregroundStyle(.green)
                }

                Text("Homebrew and these tools are free and open source. RenameConvert only runs them on files you rename yourself; the built-in pieces never leave your Mac.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .onAppear { state.refreshTools() }
    }

    // MARK: - Rows

    private func toolRow(_ info: ToolInfo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(info.isAvailable ? Color.green : (info.tool.isRequired ? Color.red : Color.orange))
                .frame(width: 8, height: 8).padding(.top, 6)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info.tool.displayName).font(.callout.weight(.medium))
                    if !info.tool.isRequired { optionalBadge }
                }
                Text(info.tool.purpose)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let path = info.path {
                    Text(path).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                    if let version = info.version {
                        Text(version).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    }
                } else {
                    Text(missingNote(for: info)).font(.caption2).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)
            if !info.isAvailable { installButton(info.tool) }
        }
        .padding(.vertical, 4)
    }

    private var builtInSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Built into macOS").font(.headline)
            Text("Part of the system — nothing to download or update.")
                .font(.caption).foregroundStyle(.secondary)
            builtInRow("PDFKit", "Reads text from PDFs; joins multi-page PDFs")
            builtInRow("macOS text engine", "Prints Word, ODT, RTF and HTML with their own fonts")
            builtInRow("Apple Vision", "Reads the text in a picture with +ocr")
            // Its own row, because it carries the button that asks for the permission.
            SpeechPermissionRow()
        }
    }

    private func builtInRow(_ name: String, _ purpose: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color.green).frame(width: 7, height: 7)
            Text(name).font(.callout.weight(.medium))
            Text(purpose).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("Built in").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var optionalBadge: some View {
        Text("optional").font(.caption2).foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
    }

    private func missingNote(for info: ToolInfo) -> String {
        switch info.tool {
        case .rsvg:
            return "Missing — SVG logos and icons cannot become PNG, JPEG or PDF yet. Everything else still works."
        case .tectonic:
            return "Missing — Markdown, plain text and documents with pictures cannot become PDF yet. Simple Word/ODT/RTF/HTML PDFs still work."
        case .ghostscript:
            return "Missing — a PDF cannot become a picture yet. ImageMagick uses it to render PDF pages."
        default:
            return "Missing on this Mac — conversions that need it will not work yet."
        }
    }

    @ViewBuilder
    private func installButton(_ tool: ExternalTool) -> some View {
        if case let .installing(current) = installer.phase, current == tool {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Installing…").font(.caption)
            }
        } else {
            Button("Download") { installer.install(tool) { state.refreshTools() } }
                .controlSize(.small)
                .disabled(installer.isInstalling || !ToolInstaller.hasHomebrew)
                .help(ToolInstaller.hasHomebrew
                      ? "Download \(tool.displayName) now"
                      : "Needs Homebrew first — see the note below")
        }
    }

    @ViewBuilder
    private var installStatus: some View {
        if installer.isInstalling {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(installer.detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        if let message = installer.message {
            Text(message)
                .font(.caption)
                .foregroundStyle(installer.isFailed ? Color.red : Color.green)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var homebrewNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Homebrew is not installed", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            Text("RenameConvert downloads tools with Homebrew, the standard package manager for macOS. Install it once from brew.sh, then the Download buttons here will work.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Open brew.sh") {
                if let url = URL(string: "https://brew.sh") { NSWorkspace.shared.open(url) }
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
    }

    private var missingFormulas: String {
        state.tools.filter { !$0.isAvailable }.map { $0.tool.brewFormula }.joined(separator: " ")
    }
}