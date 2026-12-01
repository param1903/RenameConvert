import Foundation
import ServiceManagement

/// Start-at-login for the app itself, through macOS `SMAppService` (macOS 13+).
///
/// No helper app and no LaunchAgent file: macOS records the bundle and launches it at login,
/// and the user can always turn it off in System Settings → General → Login Items.
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "on"
        case .requiresApproval: return "on, waiting for approval in Login Items"
        case .notRegistered: return "off"
        case .notFound: return "off"
        @unknown default: return "unknown"
        }
    }

    /// Applies the choice. Throws when macOS refuses (usually because the app is not in /Applications).
    static func set(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        if enabled {
            guard service.status != .enabled else { return }
            try service.register()
        } else {
            guard service.status != .notRegistered else { return }
            try service.unregister()
        }
    }
}

/// Small view model so Settings can show the real state and explain a refusal.
@MainActor
final class LaunchAtLoginModel: ObservableObject {
    @Published private(set) var isOn: Bool
    @Published private(set) var note: String?

    init() { isOn = LaunchAtLogin.isEnabled }

    func refresh() {
        isOn = LaunchAtLogin.isEnabled
        if !isOn { note = nil }
    }

    func apply(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            isOn = LaunchAtLogin.isEnabled
            if SMAppService.mainApp.status == .requiresApproval {
                note = "Allow RenameConvert under System Settings → General → Login Items."
            } else if enabled, !isOn {
                note = "macOS did not switch it on. Keep the app in Applications and try again."
            } else {
                note = nil
            }
        } catch {
            isOn = LaunchAtLogin.isEnabled
            note = "Could not change the login item: \(error.localizedDescription)"
        }
    }
}