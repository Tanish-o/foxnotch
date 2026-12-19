import AppKit

/// Builds the app and connects the pieces: features, island, FOXNOTCH's
/// menu (right-click on the fox or the island; there is no menu bar icon),
/// shortcuts, settings, login item, updates and crash detection.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    private var registry: FeatureRegistry!
    private var controller: IslandController!
    private var island: IslandWindowController!
    private var commands: AppCommandCenter!
    private var menu: FoxNotchMenu!
    private var settingsWindow: SettingsWindowController!
    private var onboarding: OnboardingWindowController!
    private var systemEvents: SystemEventManager!
    private let activities = ActivityManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let previousSessionCrashed = CrashMonitor.sessionStarted()
        // Decided before anything starts, so no permission prompt appears
        // on its own ahead of the welcome that explains it.
        let showsWelcome = OnboardingPolicy.shouldShow(defaults: .standard, settings: settings)
        Permissions.defersAutomaticPrompts = showsWelcome
        Log.app.info("\(AppIdentity.displayName, privacy: .public) \(UpdateManager.shared.displayVersion, privacy: .public) (\(AppIdentity.channel, privacy: .public)) starting")

        // Low Power Mode and "nobody can see the island" (displays asleep,
        // screen saver, session switched away): animations, samplers and
        // background checks follow it. Started first, so features see it.
        EnergyMonitor.shared.followsLowPowerMode = settings.saveEnergyInLowPowerMode
        EnergyMonitor.shared.start()

        // Features. To add one, register it here; nothing else in the core changes.
        registry = FeatureRegistry(settings: settings)
        let music = MusicFeature()
        let calendar = CalendarFeature(settings: settings)
        // Home screen: the idle state. It reads music and calendar only
        // through these read-only bridges, never their types.
        registry.register(HomeFeature(sources: HomeSources(
            music: { [weak music] in
                guard let track = music?.media.nowPlaying else { return nil }
                return HomeMusic(title: track.title, artist: track.displayArtist, appName: track.appName,
                                 isPlaying: track.isPlaying, artwork: track.artwork)
            },
            musicEnabled: { [weak self] in self?.registry.isActive(.music) ?? false },
            calendar: { [weak self, weak calendar] in
                guard let calendar, self?.registry.isActive(.calendar) == true else { return .off }
                guard calendar.service.status == .granted else { return .needsAccess }
                return .events(calendar.service.events.map {
                    HomeCalendarEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.isAllDay, color: $0.color)
                })
            },
            openCalendar: { [weak calendar] in calendar?.service.openCalendarApp() }
        )))
        registry.register(music)
        registry.register(calendar)
        // Activity modules (off until switched on in Settings › Activities).
        // They talk to the island only through the ActivityManager.
        SecretStore.shared.load(accounts: AIUsageProviders.keyAccounts + SportsProviders.keyAccounts)
        registry.register(LiveSportsFeature(settings: settings, activities: activities))
        registry.register(FileTransferFeature(settings: settings, activities: activities))
        registry.register(AIUsageFeature(settings: settings, activities: activities))
        registry.register(SystemStatsFeature(settings: settings))
        let focus = FocusFeature(settings: settings, activities: activities)
        registry.register(focus)

        controller = IslandController(registry: registry, settings: settings)
        activities.attach(host: controller)
        // FOX Companion hears only play state, tempo and the track (to
        // notice a new one) from the music engine.
        let fox = FoxCompanion(settings: settings) { [weak music] in
            let track = music?.media.nowPlaying
            return FoxCompanion.MusicSignal(isPlaying: track?.isPlaying ?? false, tempoBPM: track?.tempoBPM,
                                            trackID: track?.trackID, title: track?.title)
        }
        island = IslandWindowController(controller: controller, settings: settings, companion: fox)
        // The fox keeps quiet company during focus and reacts when a
        // session ends; it hears only that, never the timer itself.
        fox.isFocusing = { [weak focus] in focus?.isFocusing ?? false }
        focus.onMoment = { [weak fox] moment in
            guard case .finished(let outcome) = moment else { return }
            switch outcome.kind {
            case .focus: fox?.noticeFocus(.focusFinished(label: outcome.label))
            case .shortBreak, .longBreak: fox?.noticeFocus(.breakFinished)
            case .timer: fox?.noticeFocus(.timerFinished(label: outcome.label))
            }
        }

        // Mac system events (volume, brightness, power, battery, Wi-Fi,
        // Bluetooth) appear through the island's alert queue.
        systemEvents = SystemEventManager(settings: settings, host: controller)
        // The fox reacts to the same events (battery, charger, devices,
        // volume, brightness), with its own settings.
        systemEvents.onEvent = { [weak fox] event in fox?.handle(event) }
        systemEvents.extraKinds = { [weak fox] in fox?.watchedEventKinds ?? [] }
        systemEvents.start()
        fox.greetOnLaunch()

        let context = SettingsContext(settings: settings, registry: registry, updates: .shared, hotKeys: .shared)
        settingsWindow = SettingsWindowController { SettingsView(context: context, paneChanged: $0) }
        AppCommands.openSettings = { [weak self] in self?.settingsWindow.show() }
        onboarding = OnboardingWindowController(settings: settings, registry: registry) { [weak self] in
            guard let self, self.settings.isEnabled, !self.controller.isOpen else { return }
            self.controller.toggle()
        }
        AppCommands.openOnboarding = { [weak self] in self?.onboarding.show() }

        commands = AppCommandCenter(settings: settings, registry: registry, controller: controller,
                                    openSettings: { [weak self] in self?.settingsWindow.show() })
        menu = FoxNotchMenu(commands: commands)
        island.contextMenu = { [weak self] in self?.menu.make() }

        HotKeyManager.shared.onAction = { [weak self] action in self?.perform(action) }
        HotKeyManager.shared.register(knownShortcuts(settings.shortcuts))

        applyEnabledState()
        #if DEBUG
        // `--debug-open-home [starter]`: opens the island on the home screen
        // (optionally showing a starter layout, unsaved), for measuring.
        if let index = CommandLine.arguments.firstIndex(of: "--debug-open-home"),
           let home = registry.feature(.home) as? HomeFeature {
            if index + 1 < CommandLine.arguments.count,
               let starter = HomePresets.starters.first(where: { $0.name == CommandLine.arguments[index + 1] }) {
                home.layouts.debugShow(starter.make())
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.controller.open(feature: .home) }
        }
        #endif
        // Dark / Light / System for the island and every window and menu;
        // System follows macOS live, with no restart.
        AppearanceManager.start(settings: settings)
        observeChanges({ [settings] in settings.saveEnergyInLowPowerMode }) { EnergyMonitor.shared.followsLowPowerMode = $0 }
        observeChanges({ [settings] in settings.isEnabled }) { [weak self] _ in self?.applyEnabledState() }
        observeChanges({ [settings] in settings.disabledFeatures }) { [weak self] _ in self?.syncFeatures() }
        observeChanges({ [settings] in settings.enabledOptInFeatures }) { [weak self] _ in self?.syncFeatures() }
        observeChanges({ [settings] in settings.shortcuts }) { [weak self] in
            guard let self else { return }
            HotKeyManager.shared.register(self.knownShortcuts($0))
        }

        LoginItem.configureOnFirstLaunch()
        UpdateManager.shared.startAutomaticChecks(settings: settings)

        // First run: the welcome (logo, what the island does, permissions,
        // a few choices). Existing users, who launched an earlier version,
        // never see it unasked; Settings › General opens it.
        if showsWelcome {
            onboarding.show()
        } else {
            UserDefaults.standard.set(true, forKey: OnboardingPolicy.hasLaunchedBeforeKey)
        }
        if previousSessionCrashed {
            CrashMonitor.offerReport()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        registry?.deactivateAll()
        CrashMonitor.sessionEnded()
    }

    /// Opening the app again (e.g. from Finder or Spotlight) shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    private func applyEnabledState() {
        if settings.isEnabled {
            island.show()
            syncFeatures()
        } else {
            registry.deactivateAll()
            controller.reset()
            island.hide()
        }
    }

    private func syncFeatures() {
        registry.sync(host: controller, appEnabled: settings.isEnabled)
        controller.featuresChanged()
    }

    /// Drops shortcuts saved for features that no longer exist (e.g. the
    /// Notifications feature removed from Phase 1), so they don't hold on to
    /// a system-wide key combination.
    private func knownShortcuts(_ shortcuts: [ShortcutAction: KeyShortcut]) -> [ShortcutAction: KeyShortcut] {
        shortcuts.filter { action, _ in
            guard let feature = action.featureID else { return true }
            return registry.feature(feature) != nil
        }
    }

    private func perform(_ action: ShortcutAction) {
        guard settings.isEnabled else { return }
        if action == .toggleIsland {
            controller.toggleFromKeyboard()
        } else if let feature = action.featureID, registry.isActive(feature) {
            controller.toggleFromKeyboard(feature: feature)
        }
    }
}
