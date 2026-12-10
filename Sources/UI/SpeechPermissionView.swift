import AppKit
import Speech
import SwiftUI

/// Holds the Speech Recognition permission state for the Tools tab and the About tab.
///
/// The status is cheap to read, but the language model is not: finding out whether
/// macOS has a model for this language asks the framework for every locale it knows,
/// so it is done off the main thread and published back when it is ready.
final class SpeechPermissionModel: ObservableObject {
    @Published private(set) var status: SFSpeechRecognizerAuthorizationStatus = SpeechEngine.authorizationStatus
    @Published private(set) var locale: String = ""
    @Published private(set) var modelReady: Bool = false
    /// True while macOS's prompt is open, so the button cannot be pressed twice.
    @Published private(set) var isAsking: Bool = false
    /// A note for the row: the user backed out, or macOS did not grant it.
    @Published private(set) var notice: String?
    /// On-device locales the picker can offer (loaded lazily in `refresh`).
    @Published private(set) var locales: [Locale] = []
    /// What automatic selection would pick — the picker's "Auto" entry.
    @Published private(set) var automaticID: String = ""
    /// The saved choice (`""` = automatic). Persisted by `selectLocale`.
    @Published private(set) var selectedLocaleID: String = ""

    init() {
        status = SpeechEngine.authorizationStatus
        selectedLocaleID = UserDefaults.standard.string(forKey: SpeechEngine.localeDefaultsKey) ?? ""
    }

    /// Save a language choice (empty = automatic) and re-read which model it now needs.
    func selectLocale(_ identifier: String) {
        guard identifier != selectedLocaleID else { return }
        selectedLocaleID = identifier
        if identifier.isEmpty {
            UserDefaults.standard.removeObject(forKey: SpeechEngine.localeDefaultsKey)
        } else {
            UserDefaults.standard.set(identifier, forKey: SpeechEngine.localeDefaultsKey)
        }
        refresh()
    }

    /// The display name for a locale in the system's language, or the identifier itself.
    func name(for locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// Reads the permission and the language model again.
    func refresh() {
        DispatchQueue.global(qos: .userInitiated).async {
            let chosen = SpeechEngine.locale
            let ready = SpeechEngine.onDevice(chosen)
            let current = SpeechEngine.authorizationStatus
            let installed = self.locales.isEmpty ? SpeechEngine.onDeviceLocales : self.locales
            let automatic = SpeechEngine.automaticLocale.identifier
            DispatchQueue.main.async {
                self.status = current
                self.locale = chosen.identifier
                self.modelReady = ready
                self.locales = installed
                self.automaticID = automatic
            }
        }
    }

    /// Ask macOS. Its prompt is a system sheet and the call waits for the answer, so
    /// it must not run on the main thread.
    func ask() {
        guard !isAsking else { return }
        isAsking = true
        notice = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let answer = SpeechEngine.askForPermission()
            DispatchQueue.main.async {
                self.isAsking = false
                self.refresh()
                if answer == .denied || answer == .restricted {
                    self.notice = "macOS did not grant the permission. Nothing else changed — you can ask again, or turn it on in System Settings."
                } else if answer == .notDetermined {
                    self.notice = "macOS did not ask. Nothing was changed — press the button again when you are ready."
                }
            }
        }
    }

    /// The user backed out of the app's own dialog. Nothing was asked, nothing changed.
    func noteDeclined() {
        notice = "Nothing was changed — macOS will not ask until you press the button again."
    }

    /// macOS cannot show its prompt to this process. Say why, rather than asking anyway:
    /// asking from here does not produce a question, it closes the app.
    func noteBlocked(_ reason: String) {
        notice = reason
    }

    /// The app's own dialog, before macOS's one-time prompt.
    static func confirmAsk() -> Bool {
        let alert = NSAlert()
        alert.messageText = SpeechPermissionSummary.dialogTitle
        alert.informativeText = SpeechPermissionSummary.dialogMessage
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Ask macOS")
        alert.addButton(withTitle: "Not now")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Where an answered permission is changed. macOS never asks twice, so this is the
    /// only way back after a refusal.
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")

    static func openSettings() {
        guard let url = settingsURL else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The "Apple Speech" row in Settings → Tools, with the button that asks for the
/// Speech Recognition permission.
struct SpeechPermissionRow: View {
    @StateObject private var model = SpeechPermissionModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle().fill(dotColor).frame(width: 7, height: 7)
                Text("Apple Speech").font(.callout.weight(.medium))
                Text("Turns a recording's speech into text, on this Mac — the recording is never sent to Apple.")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text("Built in").font(.caption2).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(SpeechPermissionSummary.statusText(for: model.status))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.locale.isEmpty {
                    Text(SpeechPermissionSummary.modelText(locale: model.locale, modelReady: model.modelReady))
                        .font(.caption2)
                        .foregroundStyle(model.modelReady ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let notice = model.notice {
                    Text(notice).font(.caption2).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 15)

            if model.locales.count > 1 {
                HStack(spacing: 8) {
                    Text("Transcription language")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Transcription language", selection: Binding(
                        get: { model.selectedLocaleID },
                        set: { model.selectLocale($0) }
                    )) {
                        Text("Auto — \(model.name(for: Locale(identifier: model.automaticID)))")
                            .tag("")
                        ForEach(model.locales, id: \.identifier) { locale in
                            Text(model.name(for: locale))
                                .tag(locale.identifier)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
                .padding(.leading, 15)
            }

            HStack(spacing: 8) {
                Button(SpeechPermissionSummary.buttonTitle(for: model.status)) { act() }
                    .controlSize(.small)
                    .disabled(model.isAsking)
                if model.isAsking {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                }
                Spacer()
            }
            .padding(.leading, 15)
        }
        .padding(.vertical, 4)
        .onAppear { model.refresh() }
    }

    private func act() {
        switch SpeechPermissionSummary.action(for: model.status) {
        case .ask:
            // macOS can only show its one-time prompt when *it* started the app. Asked
            // from a terminal-launched copy it does not answer at all — it kills the
            // process — so the refusal is explained before anything is attempted.
            if case .blocked(let reason) = SpeechEngine.promptSafety {
                model.noteBlocked(reason)
                return
            }
            guard SpeechPermissionModel.confirmAsk() else {
                model.noteDeclined()
                return
            }
            model.ask()
        case .openSettings:
            SpeechPermissionModel.openSettings()
        }
    }

    private var dotColor: Color {
        switch model.status {
        case .authorized: return .green
        case .denied, .restricted: return .orange
        default: return .secondary
        }
    }
}
