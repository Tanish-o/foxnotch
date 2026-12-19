import Foundation

/// App-level actions the island UI can trigger without knowing about the
/// app delegate. Set once at launch by `AppDelegate`.
@MainActor
enum AppCommands {
    static var openSettings: () -> Void = {}
    /// Opens the Home Screen editor (set by the home feature, if enabled).
    static var openHomeEditor: (() -> Void)?
    /// Opens the welcome (first-launch onboarding) again, from Settings.
    static var openOnboarding: () -> Void = {}

    /// Opens Settings on one section (a `SettingsPane` raw value).
    static func openSettings(pane: String) {
        UserDefaults.standard.set(pane, forKey: "settingsSelectedPane")
        openSettings()
    }
}
