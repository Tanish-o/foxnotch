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
    case battery, power, devices, volume, brightness, media, focus, agents
    var id: String { rawValue }
    var title: String {
        switch self {
        case .battery: "Low battery"
        case .power: "Charger and charging"
        case .devices: "Devices connecting"
        case .volume: "Volume"
        case .brightness: "Display brightness"
        case .media: "Music"
        case .focus: "Focus timer"
        case .agents: "AI agents"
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
        case .focus: "Keeps quiet company during a focus session, cheers when it ends, perks up when a break is over."
        case .agents: "Watches the island while an AI agent works, celebrates when a task finishes."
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
        case .focus: "timer"
        case .agents: "sparkles"
        }
    }
}

/// How the fox spends its quiet time (Settings › FOX Companion).
enum FoxPersonality: String, CaseIterable, Identifiable, Codable {
    case shy, balanced, playful
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var detail: String {
        switch self {
        case .shy: "Mostly sits close to the notch; few speech bubbles."
        case .balanced: "Wanders, sits and looks around now and then."
        case .playful: "Roams further, more often, with the odd happy hop."
        }
    }
}

/// When the fox naps.
enum FoxIdleStyle: String, CaseIterable, Identifiable, Codable {
    case napper, normal, awake
    var id: String { rawValue }
    var title: String {
        switch self {
        case .napper: "Naps often"
        case .normal: "Normal"
        case .awake: "Stays awake"
        }
    }
    /// Quiet seconds (nothing happening in FOXNOTCH) before a nap.
    var napDelay: ClosedRange<Double>? {
        switch self {
        case .napper: 35...60
        case .normal: 75...130
        case .awake: nil
        }
    }
    /// Seconds without keyboard or mouse input before it curls up.
    var awayDelay: Double? {
        switch self {
        case .napper: 60
        case .normal: 180
        case .awake: nil
        }
    }
}

/// How much the fox moves.
enum FoxIntensity: String, CaseIterable, Identifiable, Codable {
    case calm, normal, lively
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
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

/// The view the island opens on (Settings › Personalisation › Default Home
/// View). Stored as a string: "activeActivity" or a feature id.
enum IslandStartView: Hashable, Sendable {
    /// What's going on now (music playing, a download, an agent working),
    /// and Home when nothing is. FOXNOTCH's original behaviour.
    case activeActivity
    /// Always this feature (Home, System Stats, AI Agents…). Falls back to
    /// Home if it is switched off.
    case feature(FeatureID)

    static let defaultValue = IslandStartView.activeActivity

    init(rawValue: String) {
        switch rawValue {
        case "", "activeActivity": self = .activeActivity
        default: self = .feature(FeatureID(rawValue))
        }
    }

    var rawValue: String {
        switch self {
        case .activeActivity: "activeActivity"
        case .feature(let id): id.rawValue
        }
    }
}

/// How soon the same device's same banner may show again.
enum BannerRepeatInterval: Double, CaseIterable, Identifiable, Sendable {
    case always = 0
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case oneHour = 3600
    case oneDay = 86400
    var id: Double { rawValue }
    var title: String {
        switch self {
        case .always: "Every time"
        case .fiveMinutes: "At most every 5 minutes"
        case .fifteenMinutes: "At most every 15 minutes"
        case .oneHour: "At most once an hour"
        case .oneDay: "At most once a day"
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
    /// The user's order of the island's views (Apps tiles, header buttons,
    /// swiping), as feature ids. Empty is the default (registration) order;
    /// features missing from it keep their default place after the others.
    var featureOrder: [String] { didSet { defaults.set(featureOrder, forKey: Key.featureOrder) } }
    var foxCompanionEnabled: Bool { didSet { defaults.set(foxCompanionEnabled, forKey: Key.foxCompanionEnabled) } }
    /// Opt-in features (off until the user switches them on): those that
    /// need an API key or folder access. Stored as the set switched *on*.
    private(set) var enabledOptInFeatures: Set<String> { didSet { defaults.set(Array(enabledOptInFeatures), forKey: Key.enabledOptInFeatures) } }

    // Activity modules
    /// Briefly expand the island when a provider's API limit is close or
    /// reached. The same switch as Settings › Notifications › AI usage limits.
    var aiUsageAlerts: Bool {
        get { isNoticeEnabled(.aiLimits) }
        set { setNotice(.aiLimits, enabled: newValue) }
    }
    /// Show the selected AI agent's usage around the notch while collapsed.
    var aiUsageCompact: Bool { didSet { defaults.set(aiUsageCompact, forKey: Key.aiUsageCompact) } }
    /// Show the first line of a prompt as the task's summary (read by the
    /// hook command, so it's never even recorded when off).
    var aiTaskSummaries: Bool { didSet { defaults.set(aiTaskSummaries, forKey: Key.aiTaskSummaries) } }
    /// Brief popup when an agent's task finishes (failures always show).
    /// The same switch as Settings › Notifications › AI agent tasks.
    var aiTaskPopups: Bool {
        get { isNoticeEnabled(.aiTasks) }
        set { setNotice(.aiTasks, enabled: newValue) }
    }
    /// Count token usage from the agents' own local logs (Claude Code,
    /// Codex, Gemini CLI, OpenCode). Off until the user turns it on: those
    /// logs also hold conversations, although only counters are read.
    var aiLocalUsageHistory: Bool { didSet { defaults.set(aiLocalUsageHistory, forKey: Key.aiLocalUsageHistory) } }
    /// Ask the installed Claude Code for plan limits (its own `get_usage`).
    var aiClaudeLiveLimits: Bool { didSet { defaults.set(aiClaudeLiveLimits, forKey: Key.aiClaudeLiveLimits) } }
    /// Follow agent tasks from their own session logs, without hooks.
    var aiTaskLogMonitoring: Bool { didSet { defaults.set(aiTaskLogMonitoring, forKey: Key.aiTaskLogMonitoring) } }
    /// Also post a macOS notification when an agent finishes (opt-in).
    var aiTaskSystemNotifications: Bool { didSet { defaults.set(aiTaskSystemNotifications, forKey: Key.aiTaskSystemNotifications) } }

    // Focus timer (minutes; Settings › Activities)
    var focusMinutes: Int { didSet { defaults.set(focusMinutes, forKey: Key.focusMinutes) } }
    var focusShortBreakMinutes: Int { didSet { defaults.set(focusShortBreakMinutes, forKey: Key.focusShortBreakMinutes) } }
    var focusLongBreakMinutes: Int { didSet { defaults.set(focusLongBreakMinutes, forKey: Key.focusLongBreakMinutes) } }
    /// Focus rounds before a long break.
    var focusRounds: Int { didSet { defaults.set(focusRounds, forKey: Key.focusRounds) } }
    /// Start the suggested next session (break or focus) by itself.
    var focusAutoContinue: Bool { didSet { defaults.set(focusAutoContinue, forKey: Key.focusAutoContinue) } }
    var focusSound: Bool { didSet { defaults.set(focusSound, forKey: Key.focusSound) } }
    /// Cover the screens with the countdown during breaks (A48).
    var focusBreakScreen: Bool { didSet { defaults.set(focusBreakScreen, forKey: Key.focusBreakScreen) } }
    /// A soft tick in each of the last three seconds of a session.
    var focusCountdownSound: Bool { didSet { defaults.set(focusCountdownSound, forKey: Key.focusCountdownSound) } }
    var focusBreakStyle: FocusBreakStyle { didSet { defaults.set(focusBreakStyle.rawValue, forKey: Key.focusBreakStyle) } }
    /// Master switch for distraction control during focus sessions (A49;
    /// off by default: it hides other apps).
    var focusDistractionControl: Bool { didSet { defaults.set(focusDistractionControl, forKey: Key.focusDistractionControl) } }
    /// Focus profiles (A49). The lengths above only seed Custom now.
    var focusProfiles: [FocusProfile] {
        didSet {
            if let data = try? JSONEncoder().encode(focusProfiles) { defaults.set(data, forKey: Key.focusProfiles) }
        }
    }
    var focusProfileID: String { didSet { defaults.set(focusProfileID, forKey: Key.focusProfileID) } }
    /// Also post a macOS notification when a session ends (off by default).
    var focusSystemNotifications: Bool { didSet { defaults.set(focusSystemNotifications, forKey: Key.focusSystemNotifications) } }
    /// The AI agent picked in the island (shown in the collapsed island).
    var aiSelectedAgent: String? { didSet { defaults.set(aiSelectedAgent, forKey: Key.aiSelectedAgent) } }
    /// Seconds between score refreshes while a followed match is live.
    var sportsRefreshInterval: Double { didSet { defaults.set(sportsRefreshInterval, forKey: Key.sportsRefreshInterval) } }
    /// Briefly expand the island for goals, wickets, breaks and results.
    /// The same switch as Settings › Notifications › Live sports highlights.
    var sportsHighlights: Bool {
        get { isNoticeEnabled(.sports) }
        set { setNotice(.sports, enabled: newValue) }
    }
    /// Folder watched for downloads; empty means ~/Downloads.
    var transfersFolderPath: String { didSet { defaults.set(transfersFolderPath, forKey: Key.transfersFolderPath) } }
    /// Seconds between System Stats readings while the dashboard is open
    /// (nothing is read while it is closed).
    var statsRefreshInterval: Double { didSet { defaults.set(statsRefreshInterval, forKey: Key.statsRefreshInterval) } }
    /// While macOS Low Power Mode is on, animations run at a lower frame
    /// rate and readings and background checks happen less often.
    var saveEnergyInLowPowerMode: Bool { didSet { defaults.set(saveEnergyInLowPowerMode, forKey: Key.saveEnergyInLowPowerMode) } }

    // Smart Activity Stack
    /// Automatically promote a higher-priority activity when it arrives.
    var activityAutoSwitch: Bool { didSet { defaults.set(activityAutoSwitch, forKey: Key.activityAutoSwitch) } }
    /// Show subtle stack count/dot indicators on the collapsed island when 2+ activities are active.
    var activityStackIndicators: Bool { didSet { defaults.set(activityStackIndicators, forKey: Key.activityStackIndicators) } }
    /// Anti-flicker cooldown (seconds) before non-critical activities can auto-switch.
    var activityAntiFlickerSeconds: Double { didSet { defaults.set(activityAntiFlickerSeconds, forKey: Key.activityAntiFlickerSeconds) } }
    /// Seconds before completed activities auto-expire from the stack.
    var activityCompletedTTL: Double { didSet { defaults.set(activityCompletedTTL, forKey: Key.activityCompletedTTL) } }
    /// User-customized base priorities per `ActivityCategory.rawValue`.
    var activityCategoryPriorities: [String: Int] { didSet { defaults.set(activityCategoryPriorities, forKey: Key.activityCategoryPriorities) } }
    /// Activity categories hidden from the Smart Activity Stack (stored as disabled so new categories start on).
    private(set) var disabledActivityCategories: Set<String> { didSet { defaults.set(Array(disabledActivityCategories), forKey: Key.disabledActivityCategories) } }

    // Notifications (Settings › Notifications): which banners the island
    // shows. Stored as the sets switched *off*, so everything is on by
    // default and a kind added later starts on.
    private(set) var disabledNotices: Set<String> { didSet { defaults.set(Array(disabledNotices), forKey: Key.disabledNotices) } }
    /// Indicators around the collapsed notch that are switched off.
    private(set) var disabledIndicators: Set<String> { didSet { defaults.set(Array(disabledIndicators), forKey: Key.disabledIndicators) } }
    /// Only critical alerts (critically low battery, failed AI tasks) and
    /// volume/brightness feedback show; everything else is hidden.
    var onlyCriticalNotices: Bool { didSet { defaults.set(onlyCriticalNotices, forKey: Key.onlyCriticalNotices) } }
    /// Bluetooth devices whose banners (and fox greetings) are muted,
    /// address → name (the name only labels the row in Settings).
    private(set) var mutedDevices: [String: String] { didSet { defaults.set(mutedDevices, forKey: Key.mutedDevices) } }
    /// Also show a banner when a device disconnects.
    var showDeviceDisconnects: Bool { didSet { defaults.set(showDeviceDisconnects, forKey: Key.showDeviceDisconnects) } }
    /// How soon the same device's same banner may show again.
    var deviceRepeatInterval: BannerRepeatInterval { didSet { defaults.set(deviceRepeatInterval.rawValue, forKey: Key.deviceRepeatInterval) } }
    /// FOXNOTCH handles the volume keys so macOS shows no volume indicator of
    /// its own (needs Accessibility).
    var replaceVolumeIndicator: Bool { didSet { defaults.set(replaceVolumeIndicator, forKey: Key.replaceVolumeIndicator) } }
    /// Same for the brightness keys (needs Accessibility; uses the
    /// maintainer-approved DisplayServices exception to set brightness).
    var replaceBrightnessIndicator: Bool { didSet { defaults.set(replaceBrightnessIndicator, forKey: Key.replaceBrightnessIndicator) } }

    // Appearance
    var glowIntensity: Double { didSet { defaults.set(glowIntensity, forKey: Key.glowIntensity) } }
    /// The glow reacts to what the Mac is doing (A50).
    var reactiveIsland: Bool { didSet { defaults.set(reactiveIsland, forKey: Key.reactiveIsland) } }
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
    var foxPersonality: FoxPersonality { didSet { defaults.set(foxPersonality.rawValue, forKey: Key.foxPersonality) } }
    var foxIdleStyle: FoxIdleStyle { didSet { defaults.set(foxIdleStyle.rawValue, forKey: Key.foxIdleStyle) } }
    var foxIntensity: FoxIntensity { didSet { defaults.set(foxIntensity.rawValue, forKey: Key.foxIntensity) } }
    /// Short messages beside the fox (critical battery always shows).
    var foxBubbles: Bool { didSet { defaults.set(foxBubbles, forKey: Key.foxBubbles) } }
    /// Reaction groups switched off (all on by default).
    private(set) var disabledFoxReactions: Set<String> { didSet { defaults.set(Array(disabledFoxReactions), forKey: Key.disabledFoxReactions) } }

    // Behaviour
    var expandOnHover: Bool { didSet { defaults.set(expandOnHover, forKey: Key.expandOnHover) } }
    /// Seconds to wait after the pointer leaves before collapsing.
    var collapseDelay: Double { didSet { defaults.set(collapseDelay, forKey: Key.collapseDelay) } }
    /// What the island opens on (Settings › Personalisation).
    var startView: IslandStartView { didSet { defaults.set(startView.rawValue, forKey: Key.startView) } }
    /// The welcome (first-launch onboarding) was finished or skipped.
    var onboardingCompleted: Bool { didSet { defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted) } }
    /// How many times the island has shown its "swipe or ← →" hint, and
    /// whether the user has since changed view that way (then it stops).
    var navigationHintsShown: Int { didSet { defaults.set(navigationHintsShown, forKey: Key.navigationHintsShown) } }
    var navigationHintLearned: Bool { didSet { defaults.set(navigationHintLearned, forKey: Key.navigationHintLearned) } }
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
            Key.aiUsageCompact: true,
            Key.aiTaskSummaries: true,
            Key.aiLocalUsageHistory: false,
            Key.aiClaudeLiveLimits: true,
            Key.aiTaskLogMonitoring: true,
            Key.aiTaskSystemNotifications: false,
            Key.focusMinutes: 25,
            Key.focusShortBreakMinutes: 5,
            Key.focusLongBreakMinutes: 15,
            Key.focusRounds: 4,
            Key.focusAutoContinue: false,
            Key.focusSound: true,
            Key.focusBreakScreen: true,
            Key.focusCountdownSound: false,
            Key.focusBreakStyle: FocusBreakStyle.system.rawValue,
            Key.focusDistractionControl: false,
            Key.focusSystemNotifications: false,
            Key.sportsRefreshInterval: 180.0,
            Key.transfersFolderPath: "",
            Key.replaceVolumeIndicator: true,
            Key.replaceBrightnessIndicator: true,
            Key.glowIntensity: 0.7,
            Key.reactiveIsland: true,
            Key.islandSize: IslandSize.medium.rawValue,
            Key.animationStyle: AnimationStyle.fluid.rawValue,
            Key.floatingIslandOffset: 0.0,
            Key.appearanceMode: AppearanceMode.dark.rawValue,
            Key.foxGreetingEnabled: true,
            Key.foxBubbles: true,
            Key.expandOnHover: true,
            Key.collapseDelay: 0.5,
            Key.statsRefreshInterval: 2.0,
            Key.saveEnergyInLowPowerMode: true,
            Key.showDeviceDisconnects: true,
            Key.deviceRepeatInterval: BannerRepeatInterval.fiveMinutes.rawValue,
            Key.startView: IslandStartView.defaultValue.rawValue,
            Key.activityAutoSwitch: true,
            Key.activityStackIndicators: true,
            Key.activityAntiFlickerSeconds: 3.0,
            Key.activityCompletedTTL: 15.0,
        ])

        isEnabled = defaults.bool(forKey: Key.isEnabled)
        autoCheckForUpdates = defaults.bool(forKey: Key.autoCheckForUpdates)
        displayChoice = DisplayChoice(rawValue: defaults.string(forKey: Key.displayChoice) ?? "") ?? .automatic
        disabledFeatures = Set(defaults.stringArray(forKey: Key.disabledFeatures) ?? [])
        calendarDaysAhead = defaults.integer(forKey: Key.calendarDaysAhead)
        featureOrder = defaults.stringArray(forKey: Key.featureOrder) ?? []
        foxCompanionEnabled = defaults.bool(forKey: Key.foxCompanionEnabled)
        enabledOptInFeatures = Set(defaults.stringArray(forKey: Key.enabledOptInFeatures) ?? [])
        aiUsageCompact = defaults.bool(forKey: Key.aiUsageCompact)
        aiTaskSummaries = defaults.bool(forKey: Key.aiTaskSummaries)
        aiSelectedAgent = defaults.string(forKey: Key.aiSelectedAgent)
        aiLocalUsageHistory = defaults.bool(forKey: Key.aiLocalUsageHistory)
        aiClaudeLiveLimits = defaults.bool(forKey: Key.aiClaudeLiveLimits)
        aiTaskLogMonitoring = defaults.bool(forKey: Key.aiTaskLogMonitoring)
        aiTaskSystemNotifications = defaults.bool(forKey: Key.aiTaskSystemNotifications)
        focusMinutes = defaults.integer(forKey: Key.focusMinutes)
        focusShortBreakMinutes = defaults.integer(forKey: Key.focusShortBreakMinutes)
        focusLongBreakMinutes = defaults.integer(forKey: Key.focusLongBreakMinutes)
        focusRounds = defaults.integer(forKey: Key.focusRounds)
        focusAutoContinue = defaults.bool(forKey: Key.focusAutoContinue)
        focusSound = defaults.bool(forKey: Key.focusSound)
        focusBreakScreen = defaults.bool(forKey: Key.focusBreakScreen)
        focusCountdownSound = defaults.bool(forKey: Key.focusCountdownSound)
        focusBreakStyle = FocusBreakStyle(rawValue: defaults.string(forKey: Key.focusBreakStyle) ?? "") ?? .system
        focusDistractionControl = defaults.bool(forKey: Key.focusDistractionControl)
        if let data = defaults.data(forKey: Key.focusProfiles),
           let saved = try? JSONDecoder().decode([FocusProfile].self, from: data), !saved.isEmpty {
            focusProfiles = saved
        } else {
            focusProfiles = FocusProfile.builtIns(custom: (
                focus: defaults.integer(forKey: Key.focusMinutes), shortBreak: defaults.integer(forKey: Key.focusShortBreakMinutes),
                longBreak: defaults.integer(forKey: Key.focusLongBreakMinutes), rounds: defaults.integer(forKey: Key.focusRounds),
                autoContinue: defaults.bool(forKey: Key.focusAutoContinue), breakScreen: defaults.bool(forKey: Key.focusBreakScreen)
            ))
        }
        focusProfileID = defaults.string(forKey: Key.focusProfileID) ?? ""
        focusSystemNotifications = defaults.bool(forKey: Key.focusSystemNotifications)
        sportsRefreshInterval = defaults.double(forKey: Key.sportsRefreshInterval)
        transfersFolderPath = defaults.string(forKey: Key.transfersFolderPath) ?? ""
        statsRefreshInterval = defaults.double(forKey: Key.statsRefreshInterval)
        saveEnergyInLowPowerMode = defaults.bool(forKey: Key.saveEnergyInLowPowerMode)
        activityAutoSwitch = defaults.bool(forKey: Key.activityAutoSwitch)
        activityStackIndicators = defaults.bool(forKey: Key.activityStackIndicators)
        activityAntiFlickerSeconds = defaults.double(forKey: Key.activityAntiFlickerSeconds)
        activityCompletedTTL = defaults.double(forKey: Key.activityCompletedTTL)
        activityCategoryPriorities = (defaults.dictionary(forKey: Key.activityCategoryPriorities) as? [String: Int]) ?? [:]
        disabledActivityCategories = Set(defaults.stringArray(forKey: Key.disabledActivityCategories) ?? [])
        disabledNotices = Self.loadDisabledNotices(defaults)
        disabledIndicators = Set(defaults.stringArray(forKey: Key.disabledIndicators) ?? [])
        onlyCriticalNotices = defaults.bool(forKey: Key.onlyCriticalNotices)
        mutedDevices = (defaults.dictionary(forKey: Key.mutedDevices) as? [String: String]) ?? [:]
        showDeviceDisconnects = defaults.bool(forKey: Key.showDeviceDisconnects)
        deviceRepeatInterval = BannerRepeatInterval(rawValue: defaults.double(forKey: Key.deviceRepeatInterval)) ?? .fiveMinutes
        replaceVolumeIndicator = defaults.bool(forKey: Key.replaceVolumeIndicator)
        replaceBrightnessIndicator = defaults.bool(forKey: Key.replaceBrightnessIndicator)
        glowIntensity = defaults.double(forKey: Key.glowIntensity)
        reactiveIsland = defaults.bool(forKey: Key.reactiveIsland)
        islandSize = IslandSize(rawValue: defaults.string(forKey: Key.islandSize) ?? "") ?? .medium
        animationStyle = AnimationStyle(rawValue: defaults.string(forKey: Key.animationStyle) ?? "") ?? .fluid
        floatingIslandOffset = defaults.double(forKey: Key.floatingIslandOffset)
        appearanceMode = AppearanceMode(rawValue: defaults.string(forKey: Key.appearanceMode) ?? "") ?? .dark
        foxGreetingEnabled = defaults.bool(forKey: Key.foxGreetingEnabled)
        foxAnimationsPaused = defaults.bool(forKey: Key.foxAnimationsPaused)
        disabledFoxReactions = Set(defaults.stringArray(forKey: Key.disabledFoxReactions) ?? [])
        foxPersonality = FoxPersonality(rawValue: defaults.string(forKey: Key.foxPersonality) ?? "") ?? .balanced
        foxIdleStyle = FoxIdleStyle(rawValue: defaults.string(forKey: Key.foxIdleStyle) ?? "") ?? .normal
        foxIntensity = FoxIntensity(rawValue: defaults.string(forKey: Key.foxIntensity) ?? "") ?? .normal
        foxBubbles = defaults.bool(forKey: Key.foxBubbles)
        expandOnHover = defaults.bool(forKey: Key.expandOnHover)
        collapseDelay = defaults.double(forKey: Key.collapseDelay)
        startView = IslandStartView(rawValue: defaults.string(forKey: Key.startView) ?? "")
        onboardingCompleted = defaults.bool(forKey: Key.onboardingCompleted)
        navigationHintsShown = defaults.integer(forKey: Key.navigationHintsShown)
        navigationHintLearned = defaults.bool(forKey: Key.navigationHintLearned)

        if let data = defaults.data(forKey: Key.shortcuts),
           let saved = try? JSONDecoder().decode([ShortcutAction: KeyShortcut].self, from: data) {
            shortcuts = saved
        } else {
            shortcuts = ShortcutAction.defaults
        }
    }

    /// Keys "Reset All Settings" leaves alone: onboarding progress and
    /// one-time migration markers (not preferences).
    private static let keptOnReset: Set<String> = [
        Key.onboardingCompleted, Key.navigationHintsShown, Key.navigationHintLearned, Key.noticesMigrated,
    ]

    /// Puts every preference back to its default, live (everything that
    /// observes settings follows at once; no relaunch). Home layouts, API
    /// keys in the Keychain, agent hook connections, a running Focus
    /// session and macOS permissions are not settings and are kept.
    func resetAll() {
        for key in Key.all where !Self.keptOnReset.contains(key) {
            defaults.removeObject(forKey: key)
        }
        let fresh = AppSettings(defaults: defaults)
        func take<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppSettings, T>) {
            if self[keyPath: keyPath] != fresh[keyPath: keyPath] { self[keyPath: keyPath] = fresh[keyPath: keyPath] }
        }
        take(\.isEnabled)
        take(\.autoCheckForUpdates)
        take(\.displayChoice)
        take(\.disabledFeatures)
        take(\.calendarDaysAhead)
        take(\.featureOrder)
        take(\.foxCompanionEnabled)
        take(\.enabledOptInFeatures)
        take(\.aiUsageCompact)
        take(\.aiTaskSummaries)
        take(\.aiSelectedAgent)
        take(\.aiLocalUsageHistory)
        take(\.aiClaudeLiveLimits)
        take(\.aiTaskLogMonitoring)
        take(\.aiTaskSystemNotifications)
        take(\.focusMinutes)
        take(\.focusShortBreakMinutes)
        take(\.focusLongBreakMinutes)
        take(\.focusRounds)
        take(\.focusAutoContinue)
        take(\.focusSound)
        take(\.focusBreakScreen)
        take(\.focusCountdownSound)
        take(\.focusBreakStyle)
        take(\.focusDistractionControl)
        take(\.focusProfiles)
        take(\.focusProfileID)
        take(\.focusSystemNotifications)
        take(\.sportsRefreshInterval)
        take(\.transfersFolderPath)
        take(\.statsRefreshInterval)
        take(\.saveEnergyInLowPowerMode)
        take(\.activityAutoSwitch)
        take(\.activityStackIndicators)
        take(\.activityAntiFlickerSeconds)
        take(\.activityCompletedTTL)
        take(\.activityCategoryPriorities)
        take(\.disabledActivityCategories)
        take(\.disabledNotices)
        take(\.disabledIndicators)
        take(\.onlyCriticalNotices)
        take(\.mutedDevices)
        take(\.showDeviceDisconnects)
        take(\.deviceRepeatInterval)
        take(\.replaceVolumeIndicator)
        take(\.replaceBrightnessIndicator)
        take(\.glowIntensity)
        take(\.reactiveIsland)
        take(\.islandSize)
        take(\.animationStyle)
        take(\.floatingIslandOffset)
        take(\.appearanceMode)
        take(\.foxGreetingEnabled)
        take(\.foxAnimationsPaused)
        take(\.disabledFoxReactions)
        take(\.foxPersonality)
        take(\.foxIdleStyle)
        take(\.foxIntensity)
        take(\.foxBubbles)
        take(\.expandOnHover)
        take(\.collapseDelay)
        take(\.startView)
        take(\.shortcuts)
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

    // MARK: Notifications

    func isNoticeEnabled(_ notice: IslandNotice) -> Bool {
        !disabledNotices.contains(notice.rawValue)
    }

    func setNotice(_ notice: IslandNotice, enabled: Bool) {
        if enabled {
            disabledNotices.remove(notice.rawValue)
        } else {
            disabledNotices.insert(notice.rawValue)
        }
    }

    func isIndicatorEnabled(_ indicator: IslandIndicator) -> Bool {
        !disabledIndicators.contains(indicator.rawValue)
    }

    func setIndicator(_ indicator: IslandIndicator, enabled: Bool) {
        if enabled {
            disabledIndicators.remove(indicator.rawValue)
        } else {
            disabledIndicators.insert(indicator.rawValue)
        }
    }

    func isDeviceMuted(id: String) -> Bool {
        mutedDevices[id] != nil
    }

    func setDevice(id: String, name: String, muted: Bool) {
        mutedDevices[id] = muted ? name : nil
    }

    /// Whether a system event kind's monitor is needed for banners.
    /// Volume and brightness follow their switches, because FOXNOTCH only
    /// takes over those keys while it shows them. The others always run
    /// while FOXNOTCH is on (they wait for system notifications and cost
    /// nothing at rest): their switches hide banners, never monitoring, so
    /// critical battery warnings and per-category settings keep working.
    func isSystemEventEnabled(_ kind: SystemEventKind) -> Bool {
        switch kind {
        case .volume: isNoticeEnabled(.volume)
        case .brightness: isNoticeEnabled(.brightness)
        case .power, .battery, .wifi, .bluetooth: true
        }
    }

    /// The disabled notices, moving the settings of earlier versions over
    /// once: Settings › System Events' switches (Bluetooth covered phones
    /// too) and the three activity alert switches.
    private static func loadDisabledNotices(_ defaults: UserDefaults) -> Set<String> {
        if defaults.bool(forKey: Key.noticesMigrated) {
            return Set(defaults.stringArray(forKey: Key.disabledNotices) ?? [])
        }
        var off = Set(defaults.stringArray(forKey: Key.disabledNotices) ?? [])
        let oldEvents = Set(defaults.stringArray(forKey: Key.legacyDisabledSystemEvents) ?? [])
        let eventNotices: [String: [IslandNotice]] = [
            "volume": [.volume], "brightness": [.brightness], "power": [.power],
            "battery": [.battery], "wifi": [.wifi], "bluetooth": [.bluetooth, .phones],
        ]
        for (kind, notices) in eventNotices where oldEvents.contains(kind) {
            off.formUnion(notices.map(\.rawValue))
        }
        let oldSwitches: [String: IslandNotice] = [
            Key.legacyAITaskPopups: .aiTasks, Key.legacyAIUsageAlerts: .aiLimits, Key.legacySportsHighlights: .sports,
        ]
        for (key, notice) in oldSwitches where (defaults.object(forKey: key) as? Bool) == false {
            off.insert(notice.rawValue)
        }
        defaults.set(Array(off), forKey: Key.disabledNotices)
        defaults.set(true, forKey: Key.noticesMigrated)
        return off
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

    /// `ids` (in their default order) sorted into the user's order: ids in
    /// `featureOrder` first, in that order; the rest after, in default order.
    func ordered(_ ids: [String]) -> [String] {
        Self.ordered(ids, by: featureOrder)
    }

    static func ordered(_ ids: [String], by order: [String]) -> [String] {
        guard !order.isEmpty else { return ids }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.enumerated()
            .sorted { (rank[$0.element] ?? order.count + $0.offset, $0.offset) < (rank[$1.element] ?? order.count + $1.offset, $1.offset) }
            .map(\.element)
    }

    /// Saves a new order for the given visible ids. Ids not shown (switched
    /// off) keep their relative place, so switching them on again doesn't
    /// jump them to the end.
    func setFeatureOrder(visible: [String], all: [String]) {
        let current = ordered(all)
        let shown = Set(visible)
        var queue = visible[...]
        featureOrder = current.map { shown.contains($0) ? (queue.popFirst() ?? $0) : $0 }
    }

    func resetFeatureOrder() { featureOrder = [] }

    // MARK: Focus profiles

    /// The selected Focus profile (the Custom one, or the first, if the
    /// saved choice is gone).
    var focusProfile: FocusProfile {
        focusProfiles.first { $0.id.uuidString == focusProfileID }
            ?? focusProfiles.first { $0.name == "Custom" }
            ?? focusProfiles.first
            ?? FocusProfile(name: "Custom", symbol: "slider.horizontal.3", focus: 25, shortBreak: 5, longBreak: 15, rounds: 4)
    }

    func selectFocusProfile(_ id: UUID) { focusProfileID = id.uuidString }

    /// Changes one profile in place (and saves).
    func updateFocusProfile(_ id: UUID, _ change: (inout FocusProfile) -> Void) {
        guard let index = focusProfiles.firstIndex(where: { $0.id == id }) else { return }
        var profile = focusProfiles[index]
        change(&profile)
        if profile != focusProfiles[index] { focusProfiles[index] = profile }
    }

    /// A copy of `id` (or of the selected profile), selected.
    @discardableResult
    func duplicateFocusProfile(_ id: UUID) -> UUID? {
        guard let source = focusProfiles.first(where: { $0.id == id }) else { return nil }
        var copy = source
        copy.id = UUID()
        copy.name = Self.uniqueName(source.name + " copy", among: focusProfiles.map(\.name))
        copy.symbol = "slider.horizontal.3"
        focusProfiles.append(copy)
        focusProfileID = copy.id.uuidString
        return copy.id
    }

    /// Deletes a profile (never the last one).
    func deleteFocusProfile(_ id: UUID) {
        guard focusProfiles.count > 1 else { return }
        focusProfiles.removeAll { $0.id == id }
    }

    private static func uniqueName(_ base: String, among names: [String]) -> String {
        guard names.contains(base) else { return base }
        var n = 2
        while names.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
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

    // MARK: Smart Activity Stack

    func isActivityCategoryEnabled(_ category: ActivityCategory) -> Bool {
        !disabledActivityCategories.contains(category.rawValue)
    }

    func setActivityCategory(_ category: ActivityCategory, enabled: Bool) {
        if enabled {
            disabledActivityCategories.remove(category.rawValue)
        } else {
            disabledActivityCategories.insert(category.rawValue)
        }
    }

    func priority(for category: ActivityCategory) -> Int {
        activityCategoryPriorities[category.rawValue] ?? category.defaultPriority
    }

    func orderedActivityCategories() -> [ActivityCategory] {
        ActivityCategory.allCases.sorted { lhs, rhs in
            let lp = priority(for: lhs)
            let rp = priority(for: rhs)
            if lp != rp { return lp > rp }
            return lhs.defaultPriority > rhs.defaultPriority
        }
    }

    func moveActivityCategory(_ category: ActivityCategory, by offset: Int) {
        var order = orderedActivityCategories()
        guard let index = order.firstIndex(of: category) else { return }
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
        var overrides: [String: Int] = [:]
        let base = 200
        for (idx, item) in order.enumerated() {
            overrides[item.rawValue] = item == .critical ? 1000 : base - idx * 20
        }
        activityCategoryPriorities = overrides
    }

    func resetActivityStackDefaults() {
        activityAutoSwitch = true
        activityStackIndicators = true
        activityAntiFlickerSeconds = 3.0
        activityCompletedTTL = 15.0
        activityCategoryPriorities = [:]
        disabledActivityCategories = []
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
        static let featureOrder = "featureOrder"
        static let foxCompanionEnabled = "foxCompanionEnabled"
        static let enabledOptInFeatures = "enabledOptInFeatures"
        static let legacyAIUsageAlerts = "aiUsageAlerts"
        static let aiUsageCompact = "aiUsageCompact"
        static let aiTaskSummaries = "aiTaskSummaries"
        static let legacyAITaskPopups = "aiTaskPopups"
        static let aiSelectedAgent = "aiSelectedAgent"
        static let aiLocalUsageHistory = "aiLocalUsageHistory"
        static let aiClaudeLiveLimits = "aiClaudeLiveLimits"
        static let aiTaskLogMonitoring = "aiTaskLogMonitoring"
        static let aiTaskSystemNotifications = "aiTaskSystemNotifications"
        static let focusMinutes = "focusMinutes"
        static let focusShortBreakMinutes = "focusShortBreakMinutes"
        static let focusLongBreakMinutes = "focusLongBreakMinutes"
        static let focusRounds = "focusRounds"
        static let focusAutoContinue = "focusAutoContinue"
        static let focusSound = "focusSound"
        static let focusBreakScreen = "focusBreakScreen"
        static let focusCountdownSound = "focusCountdownSound"
        static let focusBreakStyle = "focusBreakStyle"
        static let focusDistractionControl = "focusDistractionControl"
        static let focusProfiles = "focusProfiles"
        static let focusProfileID = "focusProfileID"
        static let focusSystemNotifications = "focusSystemNotifications"
        static let sportsRefreshInterval = "sportsRefreshInterval"
        static let legacySportsHighlights = "sportsHighlights"
        static let transfersFolderPath = "transfersFolderPath"
        static let statsRefreshInterval = "statsRefreshInterval"
        static let saveEnergyInLowPowerMode = "saveEnergyInLowPowerMode"
        static let activityAutoSwitch = "activityAutoSwitch"
        static let activityStackIndicators = "activityStackIndicators"
        static let activityAntiFlickerSeconds = "activityAntiFlickerSeconds"
        static let activityCompletedTTL = "activityCompletedTTL"
        static let activityCategoryPriorities = "activityCategoryPriorities"
        static let disabledActivityCategories = "disabledActivityCategories"
        static let legacyDisabledSystemEvents = "disabledSystemEvents"
        static let disabledNotices = "disabledNotices"
        static let disabledIndicators = "disabledIndicators"
        static let noticesMigrated = "noticesMigratedFromSystemEvents"
        static let onlyCriticalNotices = "onlyCriticalNotices"
        static let mutedDevices = "mutedBluetoothDevices"
        static let showDeviceDisconnects = "showBluetoothDisconnects"
        static let deviceRepeatInterval = "bluetoothRepeatInterval"
        static let startView = "islandStartView"
        static let onboardingCompleted = "onboardingCompleted"
        static let navigationHintsShown = "navigationHintsShown"
        static let navigationHintLearned = "navigationHintLearned"
        static let replaceVolumeIndicator = "replaceVolumeIndicator"
        static let replaceBrightnessIndicator = "replaceBrightnessIndicator"
        static let glowIntensity = "glowIntensity"
        static let reactiveIsland = "reactiveIsland"
        static let islandSize = "islandSize"
        static let animationStyle = "animationStyle"
        static let floatingIslandOffset = "floatingIslandOffset"
        static let appearanceMode = "appearanceMode"
        static let foxGreetingEnabled = "foxGreetingEnabled"
        static let foxAnimationsPaused = "foxAnimationsPaused"
        static let disabledFoxReactions = "disabledFoxReactions"
        static let foxPersonality = "foxPersonality"
        static let foxIdleStyle = "foxIdleStyle"
        static let foxIntensity = "foxIntensity"
        static let foxBubbles = "foxBubbles"
        static let expandOnHover = "expandOnHover"
        static let collapseDelay = "collapseDelay"
        static let shortcuts = "shortcuts"

        static let all: [String] = [
            isEnabled,
            autoCheckForUpdates,
            displayChoice,
            disabledFeatures,
            calendarDaysAhead,
            featureOrder,
            foxCompanionEnabled,
            enabledOptInFeatures,
            legacyAIUsageAlerts,
            aiUsageCompact,
            aiTaskSummaries,
            legacyAITaskPopups,
            aiSelectedAgent,
            aiLocalUsageHistory,
            aiClaudeLiveLimits,
            aiTaskLogMonitoring,
            aiTaskSystemNotifications,
            focusMinutes,
            focusShortBreakMinutes,
            focusLongBreakMinutes,
            focusRounds,
            focusAutoContinue,
            focusSound,
            focusBreakScreen,
            focusCountdownSound,
            focusBreakStyle,
            focusDistractionControl,
            focusProfiles,
            focusProfileID,
            focusSystemNotifications,
            sportsRefreshInterval,
            legacySportsHighlights,
            transfersFolderPath,
            statsRefreshInterval,
            saveEnergyInLowPowerMode,
            activityAutoSwitch,
            activityStackIndicators,
            activityAntiFlickerSeconds,
            activityCompletedTTL,
            activityCategoryPriorities,
            disabledActivityCategories,
            legacyDisabledSystemEvents,
            disabledNotices,
            disabledIndicators,
            noticesMigrated,
            onlyCriticalNotices,
            mutedDevices,
            showDeviceDisconnects,
            deviceRepeatInterval,
            startView,
            onboardingCompleted,
            navigationHintsShown,
            navigationHintLearned,
            replaceVolumeIndicator,
            replaceBrightnessIndicator,
            glowIntensity,
            reactiveIsland,
            islandSize,
            animationStyle,
            floatingIslandOffset,
            appearanceMode,
            foxGreetingEnabled,
            foxAnimationsPaused,
            disabledFoxReactions,
            foxPersonality,
            foxIdleStyle,
            foxIntensity,
            foxBubbles,
            expandOnHover,
            collapseDelay,
            shortcuts,
        ]
    }
}
