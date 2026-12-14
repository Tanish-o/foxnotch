import Foundation
import ServiceManagement

/// Launch at login via `SMAppService` (macOS 13+). Shows in
/// System Settings › General › Login Items.
@MainActor
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }
    static var needsApproval: Bool { status == .requiresApproval }

    static func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.app.error("Login item change failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Launch at login is on by default: turned on once, at first launch.
    /// Debug builds skip this so a DerivedData build never becomes a login item.
    static func configureOnFirstLaunch() {
        #if !DEBUG
        let key = "loginItemConfigured"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        setEnabled(true)
        #endif
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
