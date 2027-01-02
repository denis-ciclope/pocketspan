import Foundation
import ServiceManagement

/// Opens the app when the person logs in. macOS keeps the setting and also shows it in
/// System Settings → General → Login Items, so nothing is remembered here except the first time.
enum LoginItem {
    private static let setUp = "loginItem.setUp"

    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Turned off in System Settings. Only the person can turn it on again there.
    static var isBlocked: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// A downloaded app that was not moved runs from a temporary copy, whose path is gone after a restart.
    static func isTemporary(_ app: URL) -> Bool { app.path.contains("/AppTranslocation/") }

    /// On by default, but only once: after that it is the person's choice.
    static func setUpOnce(_ defaults: UserDefaults = .standard, app: URL = Bundle.main.bundleURL,
                          register: () throws -> Void = { try SMAppService.mainApp.register() }) {
        guard !defaults.bool(forKey: setUp), !isTemporary(app) else { return }
        do {
            try register()
            defaults.set(true, forKey: setUp)
        } catch {
            NSLog("PocketSpan: cannot open at login: %@", "\(error)")
        }
    }

    /// Returns false if it did not work.
    static func set(_ on: Bool) -> Bool {
        if on, isTemporary(Bundle.main.bundleURL) { return false }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("PocketSpan: cannot change opening at login: %@", "\(error)")
        }
        if on, isBlocked { SMAppService.openSystemSettingsLoginItems() }
        return isOn == on
    }
}
