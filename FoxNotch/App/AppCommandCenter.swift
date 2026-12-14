import AppKit

/// Everything FOXNOTCH's menu can do. The menu (right-click on the fox or
/// the island) shows these; `AppCommandCenter` performs them.
enum AppCommand: String, CaseIterable {
    case openIsland, home, apps, systemStats, editHomeScreen, settings
    case toggleEnabled, toggleFox, toggleFoxPaused
    case checkForUpdates, about, quit
}

/// What the menu needs to know to show checkmarks and greyed-out items.
struct AppCommandState {
    var version: String
    var isEnabled: Bool
    var isFoxShown: Bool
    var isFoxPaused: Bool
    var isHomeAvailable: Bool
    var isSystemStatsAvailable: Bool
    var isHomeEditorAvailable: Bool
}

@MainActor
protocol AppCommandHandling: AnyObject {
    var commandState: AppCommandState { get }
    func perform(_ command: AppCommand)
}

/// Performs FOXNOTCH's app-level commands (open the island on a feature,
/// Settings, switch FOXNOTCH or the fox on and off, updates, quit). The one
/// place these live, whatever shows them.
@MainActor
final class AppCommandCenter: AppCommandHandling {
    private let settings: AppSettings
    private let registry: FeatureRegistry
    private let controller: IslandController
    private let openSettingsWindow: () -> Void

    init(settings: AppSettings, registry: FeatureRegistry, controller: IslandController, openSettings: @escaping () -> Void) {
        self.settings = settings
        self.registry = registry
        self.controller = controller
        self.openSettingsWindow = openSettings
    }

    var commandState: AppCommandState {
        AppCommandState(
            version: UpdateManager.shared.displayVersion,
            isEnabled: settings.isEnabled,
            isFoxShown: settings.foxCompanionEnabled,
            isFoxPaused: settings.foxAnimationsPaused,
            isHomeAvailable: registry.isActive(.home),
            isSystemStatsAvailable: registry.isActive(.systemStats),
            isHomeEditorAvailable: AppCommands.openHomeEditor != nil && registry.isActive(.home)
        )
    }

    func perform(_ command: AppCommand) {
        switch command {
        case .openIsland:
            guard settings.isEnabled, !controller.isOpen else { return }
            controller.toggle()
        case .home:
            open(.home)
        case .systemStats:
            open(.systemStats)
        case .apps:
            guard settings.isEnabled else { return }
            controller.openLauncher()
        case .editHomeScreen:
            AppCommands.openHomeEditor?()
        case .settings:
            openSettingsWindow()
        case .about:
            // Settings opens on the pane it last showed (stored here).
            UserDefaults.standard.set(SettingsPane.about.rawValue, forKey: "settingsSelectedPane")
            openSettingsWindow()
        case .toggleEnabled:
            settings.isEnabled.toggle()
        case .toggleFox:
            settings.foxCompanionEnabled.toggle()
        case .toggleFoxPaused:
            settings.foxAnimationsPaused.toggle()
        case .checkForUpdates:
            Task { await UpdateManager.shared.check(userInitiated: true) }
        case .quit:
            NSApp.terminate(nil)
        }
    }

    private func open(_ feature: FeatureID) {
        guard settings.isEnabled, registry.isActive(feature) else { return }
        controller.open(feature: feature)
    }
}
