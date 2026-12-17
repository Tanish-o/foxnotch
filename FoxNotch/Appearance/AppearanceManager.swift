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
        Theme.increasesContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        apply(settings.appearanceMode)
        observeChanges({ [settings] in settings.appearanceMode }) { apply($0) }
        // Increase Contrast: Theme's high-contrast values take over. Setting
        // the appearance again makes every window resolve its colours anew.
        contrastObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [settings] _ in
            MainActor.assumeIsolated {
                let increase = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                guard increase != Theme.increasesContrast else { return }
                Theme.increasesContrast = increase
                NSApp.appearance = settings.appearanceMode == .light ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
                apply(settings.appearanceMode)
            }
        }
    }

    private static var contrastObserver: NSObjectProtocol?

    static func apply(_ mode: AppearanceMode) {
        NSApp.appearance = mode.appearance
    }
}
