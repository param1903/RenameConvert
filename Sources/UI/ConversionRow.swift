import AppKit
import SwiftUI

/// One line in "Last conversions". Clicking it shows the resulting file in Finder;
/// rows whose file is gone simply do nothing.
struct ConversionRow: View {
    let record: ConversionRecord
    var onRetry: (() -> Void)? = nil
    var onUndo: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: record.isSuccess ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .font(.system(size: 12))
                .foregroundStyle(record.isSuccess ? Color.green : Color.red)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout).lineLimit(1).truncationMode(.middle)
                Text(record.message)
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if !record.isSuccess, let onRetry, fileExists(record.sourcePath) {
                    Button("Retry", action: onRetry)
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help("Try this conversion again")
                }
                if let onUndo, record.trashEntry != nil, fileExists(record.destinationPath) {
                    Button("Undo", action: onUndo)
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help("Put the original back and move this converted copy to the Trash")
                }
            }

            Spacer(minLength: 4)

            Text(record.date, format: .dateTime.hour().minute())
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { revealInFinder() }
        .help(tooltip)
    }

    private var title: String {
        if record.sourceName != record.destinationName {
            return "\(record.sourceName) → \(record.destinationName)"
        }
        // Converting in place keeps the name; say so, or the row looks like nothing happened.
        return record.isSuccess ? "\(record.sourceName) (converted)" : record.sourceName
    }

    private var tooltip: String {
        guard fileExists(record.destinationPath) else { return record.tooltip }
        return record.tooltip + "\n\nClick to show in Finder"
    }

    private func fileExists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    private func revealInFinder() {
        let url = URL(fileURLWithPath: record.destinationPath)
        guard fileExists(record.destinationPath) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
