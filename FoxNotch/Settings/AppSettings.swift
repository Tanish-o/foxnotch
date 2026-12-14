import AppKit
import Foundation
import Observation

/// Dark (the default), Light, or follow macOS. Applies to the whole island
/// (except the idle island over a notch, which stays black: it is the
/// notch) and to every FOXNOTCH window, menu and popover. Applied by
/// `AppearanceManager`.
enum AppearanceMode: String, CaseIterable, Identifiable, Codable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
    /// `nil` follows macOS, including its automatic light/dark switching.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Groups of Mac events FOX Companion can react to, each with a setting.
enum FoxReactionCategory: String, CaseIterable, Identifiable, Codable {
    case battery, power, devices, volume, brightness, media
    var id: String { rawValue }
    var title: String {
        switch self {
        case .battery: "Low battery"
        case .power: "Charger and charging"
        case .devices: "Devices connecting"
        case .volume: "Volume"
        case .brightness: "Display brightness"
        case .media: "Music"
        }
    }
    var detail: String {
        switch self {
        case .battery: "Worried at 20%, alarmed at 10% and 5%."
        case .power: "Happy when the charger connects or the battery is full, notices when it's unplugged."
        case .devices: "Greets Bluetooth devices by name and notices when they leave."
        case .volume: "Bounces when it gets louder, ducks when quieter, reacts to mute."
        case .brightness: "Looks up at the light or settles into the dim (bigger changes only)."
        case .media: "Dances while music plays, perks up at a new track, relaxes on pause."
        }
    }
    var symbolName: String {
        switch self {
        case .battery: "battery.25percent"
        case .power: "powerplug.fill"
        case .devices: "dot.radiowaves.left.and.right"
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .media: "music.note"
        }
    }
}

enum IslandSize: String, CaseIterable, Identifiable, Codable {
    case small, medium, large
    var id: String { rawValue }
    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }
    var scale: CGFloat {
        switch self {
        case .small: 0.9
        case .medium: 1.0
        case .large: 1.12
        }
    }
}

enum AnimationStyle: String, CaseIterable, Identifiable, Codable {
    case fluid, subtle, reduced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fluid: "Fluid"
        case .subtle: "Subtle"
        case .reduced: "Reduced motion"
        }
    }
}

enum DisplayChoice: String, CaseIterable, Identifiable, Codable {
    /// The built-in notched display if there is one, otherwise the main display.
    case automatic
    /// Always the display that has the menu bar.
    case primary
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Built-in display (automatic)"
        case .primary: "Main display"
        }
    }
}

/// All user preferences, persisted in UserDefaults.
///
/// Feature on/off switches are stored as a set of *disabled* feature ids, so a
/// feature added in a later version starts enabled without a migration.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    @ObservationIgnored private let defaults: UserDefaults

    // General
    var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Key.isEnabled) } }
    var autoCheckForUpdates: Bool { didSet { defaults.set(autoCheckForUpdates, forKey: Key.autoCheckForUpdates) } }
    var displayChoice: DisplayChoice { didSet { defaults.set(displayChoice.rawValue, forKey: Key.displayChoice) } }

    // Features
    private(set) var disabledFeatures: Set<String> { didSet { defaults.set(Array(disabledFeatures), forKey: Key.disabledFeatures) } }
    var calendarDaysAhead: Int { didSet { defaults.set(calendarDaysAhead, forKey: Key.calendarDaysAhead) } }
    var foxCompanionEnabled: Bool { didSet { defaults.set(foxCompanionEnabled, forKey: Key.foxCompanionEnabled) } }
    /// Opt-in features (off until the user switches them on): those that
    /// need an API key or folder access. Stored as the set switched *on*.
    private(set) var enabledOptInFeatures: Set<String> { didSet { defaults.set(Array(enabledOptInFeatures), forKey: Key.enabledOptInFeatures) } }

    // Activity modules
    /// Briefly expand the island when a provider's API limit is close or reached.
    var aiUsageAlerts: Bool { didSet { defaults.set(aiUsageAlerts, forKey: Key.aiUsageAlerts) } }
    /// Show the selected AI agent's usage around the notch while collapsed.
    var aiUsageCompact: Bool { didSet { defaults.set(aiUsageCompact, forKey: Key.aiUsageCompact) } }
    /// Show the first line of a prompt as the task's summary (read by the
    /// hook command, so it's never even recorded when off).
    var aiTaskSummaries: Bool { didSet { defaults.set(aiTaskSummaries, forKey: Key.aiTaskSummaries) } }
    /// Brief popup when an agent's task finishes.
    var aiTaskPopups: Bool { didSet { defaults.set(aiTaskPopups, forKey: Key.aiTaskPopups) } }
    /// The AI agent picked in the island (shown in the collapsed island).
    var aiSelectedAgent: String? { didSet { defaults.set(aiSelectedAgent, forKey: Key.aiSelectedAgent) } }
    /// Seconds between score refreshes while a followed match is live.
    var sportsRefreshInterval: Double { didSet { defaults.set(sportsRefreshInterval, forKey: Key.sportsRefreshInterval) } }
    /// Briefly expand the island for goals, wickets, breaks and results.
    var sportsHighlights: Bool { didSet { defaults.set(sportsHighlights, forKey: Key.sportsHighlights) } }
    /// Folder watched for downloads; empty means ~/Downloads.
    var transfersFolderPath: String { didSet { defaults.set(transfersFolderPath, forKey: Key.transfersFolderPath) } }
    /// Seconds between System Stats readings while the dashboard is open
    /// (nothing is read while it is closed).
    var statsRefreshInterval: Double { didSet { defaults.set(statsRefreshInterval, forKey: Key.statsRefreshInterval) } }

    // System events (volume, brightness, power, battery, Wi-Fi, Bluetooth).
    // Stored as the set switched *off*, so every kind is on by default.
    private(set) var disabledSystemEvents: Set<String> { didSet { defaults.set(Array(disabledSystemEvents), forKey: Key.disabledSystemEvents) } }
    /// FOXNOTCH handles the volume keys so macOS shows no volume indicator of
    /// its own (needs Accessibility).
    var replaceVolumeIndicator: Bool { didSet { defaults.set(replaceVolumeIndicator, forKey: Key.replaceVolumeIndicator) } }
    /// Same for the brightness keys (needs Accessibility; uses the
    /// maintainer-approved DisplayServices exception to set brightness).
    var replaceBrightnessIndicator: Bool { didSet { defaults.set(replaceBrightnessIndicator, forKey: Key.replaceBrightnessIndicator) } }

    // Appearance
    var glowIntensity: Double { didSet { defaults.set(glowIntensity, forKey: Key.glowIntensity) } }
    var islandSize: IslandSize { didSet { defaults.set(islandSize.rawValue, forKey: Key.islandSize) } }
    var animationStyle: AnimationStyle { didSet { defaults.set(animationStyle.rawValue, forKey: Key.animationStyle) } }
    /// Distance below the top edge for the floating island on Macs without a notch.
    var floatingIslandOffset: Double { didSet { defaults.set(floatingIslandOffset, forKey: Key.floatingIslandOffset) } }
    /// Light, Dark or System for FOXNOTCH's windows and menus.
    var appearanceMode: AppearanceMode { didSet { defaults.set(appearanceMode.rawValue, forKey: Key.appearanceMode) } }

    // FOX Companion
    /// A short hello from the fox when FOXNOTCH starts.
    var foxGreetingEnabled: Bool { didSet { defaults.set(foxGreetingEnabled, forKey: Key.foxGreetingEnabled) } }
    /// The fox holds still (no animation, no reactions) while it stays on
    /// screen. Toggled from the fox's right-click menu.
    var foxAnimationsPaused: Bool { didSet { defaults.set(foxAnimationsPaused, forKey: Key.foxAnimationsPaused) } }
    /// Reaction groups switched off (all on by default).
    private(set) var disabledFoxReactions: Set<String> { didSet { defaults.set(Array(disabledFoxReactions), forKey: Key.disabledFoxReactions) } }

    // Behaviour
    var expandOnHover: Bool { didSet { defaults.set(expandOnHover, forKey: Key.expandOnHover) } }
    /// Seconds to wait after the pointer leaves before collapsing.
    var collapseDelay: Double { didSet { defaults.set(collapseDelay, forKey: Key.collapseDelay) } }
    var shortcuts: [ShortcutAction: KeyShortcut] {
        didSet {
            if let data = try? JSONEncoder().encode(shortcuts) {
                defaults.set(data, forKey: Key.shortcuts)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.isEnabled: true,
            Key.autoCheckForUpdates: true,
            Key.displayChoice: DisplayChoice.automatic.rawValue,
            Key.calendarDaysAhead: 7,
            Key.foxCompanionEnabled: true,
            Key.aiUsageAlerts: true,
            Key.aiUsageCompact: true,
            Key.aiTaskSummaries: true,
            Key.aiTaskPopups: true,
            Key.sportsRefreshInterval: 180.0,
            Key.sportsHighlights: true,
            Key.transfersFolderPath: "",
            Key.replaceVolumeIndicator: true,
            Key.replaceBrightnessIndicator: true,
            Key.glowIntensity: 0.7,
            Key.islandSize: IslandSize.medium.rawValue,
            Key.animationStyle: AnimationStyle.fluid.rawValue,
            Key.floatingIslandOffset: 0.0,
            Key.appearanceMode: AppearanceMode.dark.rawValue,
            Key.foxGreetingEnabled: true,
            Key.expandOnHover: true,
            Key.collapseDelay: 0.5,
            Key.statsRefreshInterval: 2.0,
        ])

        isEnabled = defaults.bool(forKey: Key.isEnabled)
        autoCheckForUpdates = defaults.bool(forKey: Key.autoCheckForUpdates)
        displayChoice = DisplayChoice(rawValue: defaults.string(forKey: Key.displayChoice) ?? "") ?? .automatic
        disabledFeatures = Set(defaults.stringArray(forKey: Key.disabledFeatures) ?? [])
        calendarDaysAhead = defaults.integer(forKey: Key.calendarDaysAhead)
        foxCompanionEnabled = defaults.bool(forKey: Key.foxCompanionEnabled)
        enabledOptInFeatures = Set(defaults.stringArray(forKey: Key.enabledOptInFeatures) ?? [])
        aiUsageAlerts = defaults.bool(forKey: Key.aiUsageAlerts)
        aiUsageCompact = defaults.bool(forKey: Key.aiUsageCompact)
        aiTaskSummaries = defaults.bool(forKey: Key.aiTaskSummaries)
        aiTaskPopups = defaults.bool(forKey: Key.aiTaskPopups)
        aiSelectedAgent = defaults.string(forKey: Key.aiSelectedAgent)
        sportsRefreshInterval = defaults.double(forKey: Key.sportsRefreshInterval)
        sportsHighlights = defaults.bool(forKey: Key.sportsHighlights)
        transfersFolderPath = defaults.string(forKey: Key.transfersFolderPath) ?? ""
        statsRefreshInterval = defaults.double(forKey: Key.statsRefreshInterval)
        disabledSystemEvents = Set(defaults.stringArray(forKey: Key.disabledSystemEvents) ?? [])
        replaceVolumeIndicator = defaults.bool(forKey: Key.replaceVolumeIndicator)
        replaceBrightnessIndicator = defaults.bool(forKey: Key.replaceBrightnessIndicator)
        glowIntensity = defaults.double(forKey: Key.glowIntensity)
        islandSize = IslandSize(rawValue: defaults.string(forKey: Key.islandSize) ?? "") ?? .medium
        animationStyle = AnimationStyle(rawValue: defaults.string(forKey: Key.animationStyle) ?? "") ?? .fluid
        floatingIslandOffset = defaults.double(forKey: Key.floatingIslandOffset)
        appearanceMode = AppearanceMode(rawValue: defaults.string(forKey: Key.appearanceMode) ?? "") ?? .dark
        foxGreetingEnabled = defaults.bool(forKey: Key.foxGreetingEnabled)
        foxAnimationsPaused = defaults.bool(forKey: Key.foxAnimationsPaused)
        disabledFoxReactions = Set(defaults.stringArray(forKey: Key.disabledFoxReactions) ?? [])
        expandOnHover = defaults.bool(forKey: Key.expandOnHover)
        collapseDelay = defaults.double(forKey: Key.collapseDelay)

        if let data = defaults.data(forKey: Key.shortcuts),
           let saved = try? JSONDecoder().decode([ShortcutAction: KeyShortcut].self, from: data) {
            shortcuts = saved
        } else {
            shortcuts = ShortcutAction.defaults
        }
    }

    /// Features that start switched off: they need an API key or access to
    /// a folder, so the user turns them on deliberately.
    /// Off until switched on. AI Usage is on by default: agent discovery
    /// needs no keys and sends nothing anywhere itself.
    static let optInFeatures: Set<String> = ["liveSports", "transfers"]

    func isFeatureEnabled(_ id: FeatureID) -> Bool {
        if Self.optInFeatures.contains(id.rawValue) {
            return enabledOptInFeatures.contains(id.rawValue)
        }
        return !disabledFeatures.contains(id.rawValue)
    }

    /// The folder the transfers module watches.
    var transfersFolderURL: URL {
        if !transfersFolderPath.isEmpty {
            return URL(fileURLWithPath: transfersFolderPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
    }

    func isSystemEventEnabled(_ kind: SystemEventKind) -> Bool {
        !disabledSystemEvents.contains(kind.rawValue)
    }

    func setSystemEvent(_ kind: SystemEventKind, enabled: Bool) {
        if enabled {
            disabledSystemEvents.remove(kind.rawValue)
        } else {
            disabledSystemEvents.insert(kind.rawValue)
        }
    }

    func setFeature(_ id: FeatureID, enabled: Bool) {
        if Self.optInFeatures.contains(id.rawValue) {
            if enabled {
                enabledOptInFeatures.insert(id.rawValue)
            } else {
                enabledOptInFeatures.remove(id.rawValue)
            }
            return
        }
        if enabled {
            disabledFeatures.remove(id.rawValue)
        } else {
            disabledFeatures.insert(id.rawValue)
        }
    }

    func isFoxReactionEnabled(_ category: FoxReactionCategory) -> Bool {
        !disabledFoxReactions.contains(category.rawValue)
    }

    func setFoxReaction(_ category: FoxReactionCategory, enabled: Bool) {
        if enabled {
            disabledFoxReactions.remove(category.rawValue)
        } else {
            disabledFoxReactions.insert(category.rawValue)
        }
    }

    func resetShortcuts() {
        shortcuts = ShortcutAction.defaults
    }

    private enum Key {
        static let isEnabled = "isEnabled"
        static let autoCheckForUpdates = "autoCheckForUpdates"
        static let displayChoice = "displayChoice"
        static let disabledFeatures = "disabledFeatures"
        static let calendarDaysAhead = "calendarDaysAhead"
        static let foxCompanionEnabled = "foxCompanionEnabled"
        static let enabledOptInFeatures = "enabledOptInFeatures"
        static let aiUsageAlerts = "aiUsageAlerts"
        static let aiUsageCompact = "aiUsageCompact"
        static let aiTaskSummaries = "aiTaskSummaries"
        static let aiTaskPopups = "aiTaskPopups"
        static let aiSelectedAgent = "aiSelectedAgent"
        static let sportsRefreshInterval = "sportsRefreshInterval"
        static let sportsHighlights = "sportsHighlights"
        static let transfersFolderPath = "transfersFolderPath"
        static let statsRefreshInterval = "statsRefreshInterval"
        static let disabledSystemEvents = "disabledSystemEvents"
        static let replaceVolumeIndicator = "replaceVolumeIndicator"
        static let replaceBrightnessIndicator = "replaceBrightnessIndicator"
        static let glowIntensity = "glowIntensity"
        static let islandSize = "islandSize"
        static let animationStyle = "animationStyle"
        static let floatingIslandOffset = "floatingIslandOffset"
        static let appearanceMode = "appearanceMode"
        static let foxGreetingEnabled = "foxGreetingEnabled"
        static let foxAnimationsPaused = "foxAnimationsPaused"
        static let disabledFoxReactions = "disabledFoxReactions"
        static let expandOnHover = "expandOnHover"
        static let collapseDelay = "collapseDelay"
        static let shortcuts = "shortcuts"
    }
}
