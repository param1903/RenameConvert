import SwiftUI

/// Holds the "Check my folders" results while its sheet is open.
final class AuditModel: ObservableObject {
    @Published var showing = false
    @Published private(set) var items: [FolderAudit.Mismatch] = []
    @Published private(set) var scanned = false
    @Published private(set) var isScanning = false

    func scan(_ folders: [URL]) {
        isScanning = true
        scanned = false
        DispatchQueue.global(qos: .userInitiated).async {
            let found = FolderAudit.scan(folders)
            DispatchQueue.main.async {
                self.items = found
                self.scanned = true
                self.isScanning = false
            }
        }
    }

    func convert(_ item: FolderAudit.Mismatch, using state: AppState) {
        items.removeAll { $0.id == item.id }
        Task { @MainActor in state.convertPicked(item.url, reveal: false, promptPages: true) }
    }

    func convertAll(using state: AppState) {
        let pending = items
        items = []
        Task { @MainActor in pending.forEach { state.convertPicked($0.url, reveal: false, promptPages: true) } }
    }
}

struct AuditSheet: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var model: AuditModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Check My Folders").font(.headline)
                Spacer()
                if model.isScanning { ProgressView().controlSize(.small) }
            }
            Text("Files whose contents disagree with their extension. Converting renames nothing — it makes the file match its name.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.isScanning {
                Spacer()
            } else if model.items.isEmpty {
                Spacer()
                Text(model.scanned ? "Everything matches — nothing to fix." : "No folders are being watched.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            } else {
                List(model.items) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.url.lastPathComponent)
                                .font(.callout).lineLimit(1).truncationMode(.middle)
                            Text("is \(item.realFormat.uppercased()), but the name says .\(item.target)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Convert") { model.convert(item, using: state) }
                            .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 220)
            }

            Divider()

            HStack {
                Text(model.items.isEmpty ? "" : "\(model.items.count) left to fix")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Convert All") { model.convertAll(using: state) }
                    .disabled(model.items.isEmpty || model.isScanning)
                Button("Close") { model.showing = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 540, height: 400)
        .onAppear { if !model.scanned { model.scan(state.watchedFolders) } }
    }
}
