import Foundation
import Speech

/// What the app says about Speech Recognition, in one place.
///
/// Every state macOS can report has a sentence, a button label and an action here, so
/// the wording cannot drift between the Tools tab, the About tab and the test suite.
/// The functions are pure — a status in, text out — so the suite can check all four
/// states without ever being granted the permission. (A binary run from a terminal can
/// never be granted it, so the wording is the only part the suite can reach.)
enum SpeechPermissionSummary {
    /// What the button does in each state.
    enum Action {
        /// Ask macOS — the one-time prompt.
        case ask
        /// Open System Settings, where an answered permission can be changed.
        case openSettings
    }

    /// The short name of a state: `notDetermined`, `authorized`, `denied`, `restricted`.
    static func statusName(for status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }

    /// The status sentence, shown under the button.
    static func statusText(for status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized:
            return "Allowed. Rename a recording to name.txt and it becomes text."
        case .denied:
            return "Refused. macOS will not ask again — change it in System Settings."
        case .restricted:
            return "Not allowed on this Mac — a setting here blocks it."
        case .notDetermined:
            return "Not asked yet. macOS will ask once, and remember your answer."
        @unknown default:
            return "Not asked yet. macOS will ask once, and remember your answer."
        }
    }

    /// What the button does in this state.
    static func action(for status: SFSpeechRecognizerAuthorizationStatus) -> Action {
        switch status {
        case .notDetermined:
            return .ask
        case .authorized, .denied, .restricted:
            return .openSettings
        @unknown default:
            return .ask
        }
    }

    /// The label on the button.
    static func buttonTitle(for status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch action(for: status) {
        case .ask:
            return "Allow speech…"
        case .openSettings:
            return "Open System Settings…"
        }
    }

    /// The language model line.
    ///
    /// Permission alone is not enough: macOS also needs a model for the language, and
    /// without one the app refuses the recording with "the on-device model for … is not
    /// installed". Saying so next to the button saves the user from allowing the
    /// permission and then wondering why speech still does not work.
    static func modelText(locale: String, modelReady: Bool) -> String {
        modelReady
            ? "On-device model for \(locale): installed."
            : "On-device model for \(locale): not installed — turn on Dictation in System Settings → Keyboard → Dictation to download it (once)."
    }

    /// The app's own dialog, shown before macOS's one-time prompt.
    ///
    /// macOS asks exactly once and then remembers the answer, so a mis-tap on "Don't
    /// Allow" costs a trip to System Settings. The app's own words come first, and
    /// "Not now" backs out with nothing changed.
    static let dialogTitle = "Allow speech to text?"

    static let dialogMessage = """
    RenameConvert would like to use macOS Speech Recognition to turn a recording into text.

    • The recognition happens on this Mac — the recording is never sent to Apple.
    • macOS will ask you once and remember the answer. If you say no, you can change it later in System Settings → Privacy & Security → Speech Recognition.

    Nothing happens until you allow it.
    """
}
