import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            controls
            Divider()
            recordsSection
            Divider()
            footer
        }
        .frame(width: 390)
        .background(.regularMaterial)
        // Dropping files here converts them through the same picked path as the button.
        .dropDestination(for: URL.self) { urls, _ in
            var accepted = false
            for url in urls where url.isFileURL {
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                guard !isDirectory else { continue }
                state.convertPicked(url, reveal: false, promptPages: true)
                accepted = true
            }
            return accepted
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            if let icon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
            } else {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 18, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("RenameConvert").font(.headline)
                Text(statusLine)
                    .font(.caption)
                    .foregroundStyle(state.watcherError != nil ? Color.red : (state.isPaused ? Color.orange : Color.secondary))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $state.isPaused) {
                Text("Pause Watching").font(.callout)
            }
            .toggleStyle(.switch).controlSize(.small)

            if let working = state.workingFile {
                workingRow(working)
            }

            HStack(spacing: 8) {
                Button {
                    state.undoLast()
                } label: {
                    Label("Undo Last", systemImage: "arrow.uturn.backward")
                }
                .disabled(!state.canUndo)
                .help(state.canUndo ? "Put the original back and move the converted copy to the Trash" : "Nothing to undo yet")

                Spacer(minLength: 0)

                ConvertFileButton()
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button {
                    state.copyErrorLog()
                } label: {
                    Label("Copy Error Log", systemImage: "doc.on.doc.fill")
                }
                .buttonStyle(.link)
                .foregroundStyle(hasFailure ? Color.red : Color.secondary)
                .help("Copy a full report — file paths, commands run, exit codes, stderr — to the clipboard")
            }
        }
        .padding(12)
    }

    private func workingRow(_ working: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ProgressView().controlSize(.small).scaleEffect(0.8).padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text("Converting \(working)")
                    .font(.caption).lineLimit(1).truncationMode(.middle)
                if let note = state.workingNote {
                    Text(note)
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if let started = state.workingStartedAt {
                Text(timerInterval: started ... Date.distantFuture, countsDown: false)
                    .font(.caption2).monospacedDigit().foregroundStyle(.tertiary)
            }
            if state.canCancel {
                Button("Cancel") { state.cancelCurrent() }
                    .buttonStyle(.link)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .help("Stop this conversion. The original will not be changed.")
            }
        }
    }

    private var recordsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Last conversions")
                    .font(.caption).fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                if !state.records.isEmpty {
                    Text("\(state.records.count) of \(AppState.maxRecords)")
                        .font(.caption2).foregroundStyle(.tertiary)
                    Button("Clear All") { state.clearRecords() }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help("Clear this list. Undo Last still works.")
                }
            }

            if state.records.isEmpty {
                Text(emptyHint)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(state.records) { record in
                            ConversionRow(record: record, onRetry: { state.retry(record) },
                                            onUndo: { state.undo(record: record) })
                            if record.id != state.records.last?.id {
                                Divider().padding(.leading, 22)
                            }
                        }
                    }
                }
                .frame(maxHeight: 250)
            }
        }
        .padding(12)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Settings…") { SettingsWindow.shared.show() }
                .buttonStyle(.link)
            Spacer()
            Text("v\(AppInfo.version)")
                .font(.caption2).foregroundStyle(.tertiary)
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.link)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    // MARK: - Text

    /// The error log is a quiet link until an actual failure makes it worth noticing.
    private var hasFailure: Bool { state.records.contains { !$0.isSuccess } }

    private var statusLine: String {
        if let error = state.watcherError { return "⚠︎ \(error)" }
        let names = state.watchedFolders.map(\.lastPathComponent)
        if names.isEmpty { return "No folder selected — open Settings to pick one" }
        let summary = names.count <= 2
            ? names.joined(separator: ", ")
            : "\(names.prefix(2).joined(separator: ", ")) (+\(names.count - 2))"
        return state.isPaused ? "Paused — not watching \(summary)" : "Watching \(summary)"
    }

    private var emptyHint: String {
        """
        No conversions yet.

        Rename a file in a watched folder:
        • photo.heic → photo.jpg
        • photo.jpg → photo+min.jpg
        """
    }
}
