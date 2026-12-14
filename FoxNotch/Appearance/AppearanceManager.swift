import AppKit

/// The one place FOXNOTCH's appearance is applied: Settings › Appearance
/// (Dark by default, Light, or System) becomes the app's `NSAppearance`.
///
/// Everything inherits it: the island panel and the fox (their colours are
/// `Theme` tokens with a light and a dark value), Settings, the Home Screen
/// editor, FOXNOTCH's menu and popovers. With System the app appearance is
/// `nil`, so AppKit follows macOS, including its automatic light/dark
/// switching, live, and SwiftUI redraws with the new colours: no restart
/// and no rebuilt views, so nothing flickers.
@MainActor
enum AppearanceManager {
    static func start(settings: AppSettings) {
        apply(settings.appearanceMode)
        observeChanges({ [settings] in settings.appearanceMode }) { apply($0) }
    }

    static func apply(_ mode: AppearanceMode) {
        NSApp.appearance = mode.appearance
    }
}
