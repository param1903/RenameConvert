import AppKit
import Foundation
import SwiftUI

/// State behind the "Which pages?" / "Resolution" window: first page, every page, or the
/// pages typed in, plus the output resolution and the keep-original tick. One model serves
/// both places the question is asked — the Convert chooser (after a picture format is
/// picked) and a plain Finder rename of a PDF or document.
final class PageChoiceModel: ObservableObject {
    enum Mode {
        case first, every, specific
    }

    let pageCount: Int
    let pageWidth: Double
    let pageHeight: Double
    let stem: String
    /// Extension as typed (`jpeg`) — the name a single picture gets.
    let typedExt: String
    /// Canonical extension (`jpg`) — what the pages inside a folder are named.
    let targetExt: String
    /// The source's real extension (`pdf`, `docx`) — names shown in the keep-original text.
    let realExtension: String
    let isPDF: Bool
    /// Non-nil when keeping is already decided (`+keep` or Settings); the tick is locked on.
    let keepFixed: String?

    @Published var mode: Mode = .first
    @Published var specificText = ""
    @Published var dpi: Int = PageSelection.defaultDPI
    /// The dialog's own "keep the original" tick: this conversion only, off by default
    /// (on and locked when `+keep` or the Settings option already says keep).
    @Published var keepOriginal: Bool

    init(info: PagePromptInfo) {
        self.pageCount = info.pageCount
        self.pageWidth = info.pageWidth
        self.pageHeight = info.pageHeight
        self.stem = info.stem
        self.typedExt = info.typedExtension
        self.targetExt = info.targetExtension
        self.realExtension = info.realExtension
        self.isPDF = info.isPDF
        self.keepFixed = info.keepFixed
        self.keepOriginal = info.keepFixed != nil
    }

    var noun: String { isPDF ? "PDF" : "document" }

    var selection: [Int] {
        if pageCount <= 1 { return [1] }
        switch mode {
        case .first:
            return [1]
        case .every:
            return Array(1 ... max(pageCount, 1))
        case .specific:
            if case .pages(let pages) = PageSelection.parse(specificText, pageCount: pageCount, noun: noun) {
                return pages
            }
            return []
        }
    }

    var specificError: String? {
        guard pageCount > 1, mode == .specific else { return nil }
        if case .error(let message) = PageSelection.parse(specificText, pageCount: pageCount, noun: noun) {
            return message
        }
        return nil
    }

    var canConvert: Bool {
        pageCount <= 1 || mode != .specific || (specificError == nil && !selection.isEmpty)
    }

    func pixelSize(for dpi: Int) -> (width: Int, height: Int) {
        PageSelection.pixelSize(pageWidth: pageWidth, pageHeight: pageHeight, dpi: dpi, target: targetExt)
    }

    func pixelChipLabel(_ dpi: Int) -> String {
        let size = pixelSize(for: dpi)
        return "\(size.width) × \(size.height)"
    }

    var preview: String {
        let pages = selection
        if pages.isEmpty {
            return "Type the pages to make — for example 8–15, 20."
        }
        let size = pixelSize(for: dpi)
        let perPage = PageSelection.estimatedBytes(pageWidth: pageWidth, pageHeight: pageHeight,
                                                   dpi: dpi, target: targetExt, pages: 1)
        let total = perPage * Int64(pages.count)
        if pages.count == 1 {
            let pageNote = pages[0] != 1 ? " (page \(pages[0]))" : ""
            return "Creates one picture: \(stem).\(typedExt)\(pageNote) at \(dpi) dpi — "
                + "\(size.width) × \(size.height) px. Approx. size: ~\(PageSelection.humanBytes(total))."
        }
        return "Creates folder \(stem) with "
            + PageSelection.describe(pages, pageCount: pageCount, ext: targetExt)
            + " — \(pages.count) pictures at \(dpi) dpi "
            + "(\(size.width) × \(size.height) px each). Approx. size: ~\(PageSelection.humanBytes(perPage)) per page"
            + " · ~\(PageSelection.humanBytes(total)) total."
    }

    var keepLabel: String {
        let plural = selection.count == 1 ? "" : "s"
        return isPDF ? "Keep the original PDF beside the picture\(plural)"
                     : "Keep the original document beside the picture\(plural)"
    }

    var keepHelper: String {
        if let keepFixed { return keepFixed }
        let ext = realExtension.isEmpty ? typedExt : realExtension
        let original = "\(stem).\(ext)"
        let trashName = "\(stem)-original.\(ext)"
        if keepOriginal {
            let plural = selection.count == 1 ? "" : "s"
            return "The \(noun) stays here as \(original), next to the picture\(plural)."
        }
        return "Off: \(original) goes to the Trash as \(trashName) — Undo brings it back."
    }
}

/// The choices themselves. `onConvert` always receives a concrete choice
/// (`[1]` for first page only); cancellation is the caller's separate path.
struct PageChoiceView: View {
    @ObservedObject var model: PageChoiceModel
    let heading: String
    let subheading: String
    let onConvert: (ChosenPages) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.badge.arrow.up")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(heading).font(.headline)
                    Text(subheading)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if model.pageCount > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    choiceRow(.first, title: "First page only",
                              detail: "One picture named \(model.stem).\(model.typedExt).")
                    choiceRow(.every, title: "Every page",
                              detail: "A folder “\(model.stem)” with "
                              + "\(PageSelection.pageName(1, pageCount: model.pageCount, ext: model.targetExt)) to "
                              + PageSelection.pageName(model.pageCount, pageCount: model.pageCount, ext: model.targetExt) + ".")
                    specificRow
                }
                if let error = model.specificError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Resolution").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 6) {
                    ForEach(PageSelection.dpiOptions, id: \.self) { value in
                        resolutionChip(value)
                    }
                }
            }
            Text(model.preview)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Toggle(model.keepLabel, isOn: $model.keepOriginal)
                    .toggleStyle(.checkbox)
                    .disabled(model.keepFixed != nil)
                Text(model.keepHelper)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.escape, modifiers: [])
                Button("Convert") { convert() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canConvert)
            }
        }
        .onExitCommand { onCancel() }
    }

    private func convert() {
        onConvert(ChosenPages(pages: model.selection, dpi: model.dpi, keepOriginal: model.keepOriginal))
    }

    private func resolutionChip(_ value: Int) -> some View {
        let selected = model.dpi == value
        return Button { model.dpi = value } label: {
            VStack(spacing: 1) {
                Text("\(value) dpi")
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                Text(model.pixelChipLabel(value))
                    .font(.system(size: 10))
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(selected ? Color.accentColor : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? Color.clear : Color.primary.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private func choiceRow(_ mode: PageChoiceModel.Mode, title: String, detail: String) -> some View {
        Button { model.mode = mode } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: model.mode == mode ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(model.mode == mode ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(model.mode == mode ? Color.accentColor.opacity(0.10) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var specificRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { model.mode = .specific } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: model.mode == .specific ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(model.mode == .specific ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Specific pages").font(.subheadline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if model.mode == .specific {
                TextField("8–15, 20", text: $model.specificText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { if model.canConvert { convert() } }
                Text("Pages are numbered from 1. Use commas for separate pages and a dash for a range — spaces don’t matter.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(model.mode == .specific ? Color.accentColor.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Shows the pages/resolution prompt (a plain Finder rename, Convert a File…). `ask` blocks
/// the calling work-queue thread while the window is answered on the main thread, so jobs
/// stay strictly one at a time and the prompt is answered before any file is touched.
@MainActor
final class PagePromptPresenter: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var completion: ((ChosenPages?) -> Void)?

    private final class Box: @unchecked Sendable {
        var choice: ChosenPages?
    }

    nonisolated func ask(_ info: PagePromptInfo) -> ChosenPages? {
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box()
        DispatchQueue.main.async { [weak self] in
            Task { @MainActor in
                self?.present(info) { choice in
                    box.choice = choice
                    semaphore.signal()
                }
            }
        }
        semaphore.wait()
        return box.choice
    }

    private func present(_ info: PagePromptInfo, completion: @escaping (ChosenPages?) -> Void) {
        finish(nil)
        self.completion = completion
        let model = PageChoiceModel(info: info)
        let sourceName = "\(info.stem).\(info.realExtension.isEmpty ? info.typedExtension : info.realExtension)"
        let targetName = "\(info.stem).\(info.typedExtension)"
        let multi = info.pageCount > 1
        let heading = multi ? "Which pages?" : "Resolution"
        let question: String
        if info.isPDF {
            question = multi
                ? "This PDF has \(info.pageCount) pages. Which pages should become pictures?"
                : "This PDF has 1 page. Choose how sharp the picture should be."
        } else {
            question = multi
                ? "This document prints on \(info.pageCount) pages. Which pages should become pictures?"
                : "This document has 1 page. Choose how sharp the picture should be."
        }
        let view = PageChoiceView(
            model: model,
            heading: heading,
            subheading: "\(sourceName) → \(targetName)\n\(question)",
            onConvert: { [weak self] choice in self?.finish(choice) },
            onCancel: { [weak self] in self?.finish(nil) }
        )
        .padding(16)
        .frame(width: 500)
        let hosting = NSHostingController(rootView: view)
        let created = NSWindow(contentViewController: hosting)
        created.title = targetName
        created.styleMask = [.titled, .closable]
        created.isReleasedWhenClosed = false
        created.delegate = self
        created.center()
        window = created
        NSApp.activate(ignoringOtherApps: true)
        created.makeKeyAndOrderFront(nil)
    }

    private func finish(_ choice: ChosenPages?) {
        guard let completion else { return }
        self.completion = nil
        let closing = window
        window = nil
        closing?.close()
        completion(choice)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        finish(nil)
        return true
    }
}
