import Combine
import SwiftUI

/// Everything the Settings screens need.
@MainActor
struct SettingsContext {
    let settings: AppSettings
    let registry: FeatureRegistry
    let updates: UpdateManager
    let hotKeys: HotKeyManager
}

/// The sections of Settings, in sidebar order, grouped like System Settings.
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    // Raw values are stored (the last pane shown), so existing ones keep
    // their names even where the title changed.
    case general, appearance, personalisation, island
    case homeScreen, music, calendar, systemPerformance, activities, fox
    case notifications, features, shortcuts, accessibility, permissions
    case about, aiAgents, focus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .personalisation: "Personalisation"
        case .homeScreen: "Dashboard"
        case .music: "Music"
        case .calendar: "Calendar"
        case .systemPerformance: "System & Performance"
        case .fox: "FOX Companion"
        case .island: "Dynamic Island"
        case .features: "Views & Features"
        case .notifications: "Notifications"
        case .activities: "Live Activities"
        case .accessibility: "Accessibility"
        case .shortcuts: "Keyboard Shortcuts"
        case .permissions: "Privacy & Permissions"
        case .about: "About & Updates"
        case .aiAgents: "AI Agents"
        case .focus: "Focus"
        }
    }

    var symbolName: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "circle.lefthalf.filled"
        case .personalisation: "sparkles"
        case .homeScreen: "square.grid.2x2.fill"
        case .music: "music.note"
        case .calendar: "calendar"
        case .systemPerformance: "gauge.with.dots.needle.67percent"
        case .accessibility: "accessibility"
        case .fox: "pawprint.fill"
        case .island: "capsule.fill"
        case .features: "puzzlepiece.extension.fill"
        case .notifications: "bell.badge.fill"
        case .activities: "bolt.fill"
        case .shortcuts: "keyboard.fill"
        case .permissions: "hand.raised.fill"
        case .about: "info"
        case .aiAgents: "brain"
        case .focus: "timer"
        }
    }

    /// Icon tile colour, as System Settings gives each pane its own.
    var color: Color {
        switch self {
        case .general: .gray
        case .appearance: Color(red: 0.2, green: 0.2, blue: 0.25)
        case .personalisation: Theme.purple
        case .homeScreen: .blue
        case .music: .pink
        case .calendar: .red
        case .systemPerformance: .teal
        case .accessibility: .blue
        case .fox: .orange
        case .island: Theme.purple
        case .features: .indigo
        case .notifications: .red
        case .activities: .green
        case .shortcuts: .gray
        case .permissions: .blue
        case .about: .gray
        case .aiAgents: Theme.purpleDeep
        case .focus: .indigo
        }
    }

    /// Sidebar groups, each under a small heading (nil: no heading).
    static let groups: [[SettingsPane]] = [
        [.general, .appearance, .accessibility, .shortcuts],
        [.island, .personalisation, .homeScreen, .features],
        [.activities, .focus, .music, .calendar, .aiAgents, .fox],
        [.systemPerformance, .notifications, .permissions],
        [.about],
    ]
    static let groupTitles: [String?] = ["FOXNOTCH", "Island", "Activities", "System", nil]

    /// Extra words the sidebar search matches, so a setting can be found
    /// by what it does, not only by its section's name.
    var keywords: String {
        switch self {
        case .general: "startup login enable quit welcome behaviour"
        case .appearance: "theme dark light system glow size animations liquid glass colour transparency"
        case .accessibility: "contrast reduce motion readability"
        case .shortcuts: "keyboard hotkeys shortcuts"
        case .island: "dimensions position expansion hover click notch display floating"
        case .personalisation: "default home view start open"
        case .homeScreen: "home widgets layout order reorder drag reset tiles apps"
        case .features: "show hide visibility switch on off"
        case .activities: "smart activity stack priority sports downloads transfers iphone"
        case .focus: "pomodoro timer break profiles deep work coding study reading gaming distraction apps hide block do not disturb shortcuts notifications calls messages strict flexible full screen countdown"
        case .music: "spotify apple music player visualizer"
        case .calendar: "events countdown"
        case .aiAgents: "claude codex gemini cursor opencode usage limits tokens tasks hooks completion"
        case .fox: "companion animations reactions personality mood idle sleep bubbles greeting intensity playful shy"
        case .systemPerformance: "battery low power mode refresh energy cpu stats"
        case .notifications: "alerts banners sounds priorities quiet critical indicators"
        case .permissions: "privacy automation calendars accessibility bluetooth location local"
        case .about: "version updates check github support reset"
        }
    }

    func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(separator: " ")
        let text = (title + " " + keywords).lowercased()
        return words.allSatisfy { text.contains($0) }
    }
}

/// A System Settings–style icon: a white symbol on a coloured rounded square.
struct SettingsIcon: View {
    let pane: SettingsPane

    var body: some View {
        if pane == .about {
            // About FOXNOTCH carries the FOXNOTCH logo (the app icon).
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(pane.color.gradient)
                .frame(width: 20, height: 20)
                .overlay {
                    Image(systemName: pane.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
        }
    }
}

struct SettingsView: View {
    let context: SettingsContext
    @AppStorage private var selection: SettingsPane
    /// Tells the window which section is showing (its title, as in
    /// System Settings).
    let paneChanged: (SettingsPane) -> Void

    init(context: SettingsContext, store: UserDefaults = .standard, paneChanged: @escaping (SettingsPane) -> Void = { _ in }) {
        self.context = context
        self.paneChanged = paneChanged
        _selection = AppStorage(wrappedValue: .general, "settingsSelectedPane", store: store)
    }

    @State private var search = ""

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { selection }, set: { if let pane = $0 { selection = pane } })) {
                ForEach(SettingsPane.groups.indices, id: \.self) { index in
                    let panes = SettingsPane.groups[index].filter { search.isEmpty || $0.matches(search) }
                    if !panes.isEmpty {
                        Section {
                            ForEach(panes) { pane in
                                Label {
                                    Text(pane.title)
                                } icon: {
                                    SettingsIcon(pane: pane)
                                }
                                .tag(pane)
                            }
                        } header: {
                            if let title = SettingsPane.groupTitles[index], search.isEmpty {
                                Text(title)
                            }
                        }
                    }
                }
                if !search.isEmpty, !SettingsPane.allCases.contains(where: { $0.matches(search) }) {
                    Text("No Results")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $search, placement: .sidebar, prompt: "Search")
            .onSubmit(of: .search) {
                if let first = SettingsPane.groups.joined().first(where: { $0.matches(search) }) { selection = first }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 225, max: 270)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail(for: selection)
                .id(selection)
                .transition(.opacity)
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.smooth(duration: 0.2), value: selection)
        .frame(minWidth: 720, minHeight: 480)
        .tint(Theme.purple)
        .onChange(of: selection, initial: true) { _, pane in paneChanged(pane) }
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        let settings = context.settings
        switch pane {
        case .general: GeneralSettingsView(settings: settings, updates: context.updates)
        case .appearance: AppearanceSettingsView(settings: settings)
        case .personalisation: PersonalisationSettingsView(settings: settings, registry: context.registry)
        case .homeScreen: HomeScreenSettingsView(settings: settings, registry: context.registry)
        case .fox: FoxSettingsView(settings: settings)
        case .island: IslandSettingsView(settings: settings)
        case .features: FeatureSettingsView(settings: settings, registry: context.registry)
        case .notifications: NotificationSettingsView(settings: settings, registry: context.registry)
        case .activities: ActivitiesSettingsView(settings: settings, part: .liveActivities)
        case .aiAgents: ActivitiesSettingsView(settings: settings, part: .aiAgents)
        case .focus: FocusSettingsView(settings: settings)
        case .music: MusicSettingsView(settings: settings)
        case .calendar: CalendarSettingsView(settings: settings)
        case .systemPerformance: SystemPerformanceSettingsView(settings: settings)
        case .accessibility: AccessibilitySettingsView(settings: settings)
        case .shortcuts: ShortcutSettingsView(settings: settings, registry: context.registry, hotKeys: context.hotKeys)
        case .permissions: PermissionsSettingsView()
        case .about: AboutSettingsView(settings: settings, registry: context.registry, updates: context.updates)
        }
    }
}

/// A row's secondary explanation, in System Settings' caption style.
struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A toggle with a title and a caption under it.
struct DetailToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Caption(detail)
            }
        }
    }
}

/// A slider with its value shown on the right.
private struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let format: (Double) -> String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                if let step {
                    Slider(value: $value, in: range, step: step)
                } else {
                    Slider(value: $value, in: range)
                }
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            .frame(maxWidth: 260)
        }
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings
    let updates: UpdateManager
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var needsApproval = LoginItem.needsApproval
    @State private var welcomeReset = false

    var body: some View {
        Form {
            Section {
                Toggle("Enable FOXNOTCH", isOn: $settings.isEnabled)
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, value in
                        LoginItem.setEnabled(value)
                        launchAtLogin = LoginItem.isEnabled
                        needsApproval = LoginItem.needsApproval
                    }
                if needsApproval {
                    LabeledContent {
                        Button("Open Login Items") { LoginItem.openSystemSettings() }
                    } label: {
                        Caption("Approve FOXNOTCH in Login Items to finish.")
                    }
                }
                Picker("Show the island on", selection: $settings.displayChoice) {
                    ForEach(DisplayChoice.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Caption("FOXNOTCH has no menu bar icon: right-click the fox (or the island) for its menu. With FOXNOTCH switched off, open it again from Applications to get here.")
            }

            Section {
                LabeledContent {
                    Button("Show Welcome…") { AppCommands.openOnboarding() }
                } label: {
                    Text("Welcome and setup")
                    Caption("The guide from the first launch: what FOXNOTCH does, its permissions, island setup and the fox.")
                }
                if OnboardingPolicy.offersReset {
                    LabeledContent {
                        Button("Reset Welcome") {
                            OnboardingPolicy.reset(defaults: .standard, settings: settings)
                            welcomeReset = true
                        }
                        .disabled(welcomeReset)
                    } label: {
                        Text("Reset Welcome (testing)")
                        Caption(welcomeReset
                                ? "Done: the welcome opens at the next launch, as on a new install. Your settings are kept."
                                : "Makes the welcome open at the next launch, as on a new install. Settings are kept. Beta builds only.")
                    }
                }
            }

            Section {
                LabeledContent {
                    Button("Quit FOXNOTCH") { NSApp.terminate(nil) }
                } label: {
                    Text("Quit")
                    Caption("FOXNOTCH stops until you open it again (or at your next login, if it opens at login).")
                }
            }

        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = LoginItem.isEnabled
            needsApproval = LoginItem.needsApproval
        }
    }

}

// MARK: - Appearance

private struct AppearanceSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                LabeledContent("Appearance") {
                    HStack(spacing: 14) {
                        ForEach(AppearanceMode.allCases) { mode in
                            AppearanceTile(mode: mode, isSelected: settings.appearanceMode == mode) {
                                settings.appearanceMode = mode
                            }
                        }
                    }
                }
            } footer: {
                Caption("Applies to the whole island (music, calendar, Apps, System Stats, Home Screen, alerts, the fox's bubbles) and to Settings, the Home Screen editor and menus. System follows macOS as it switches. Collapsed around the notch, the island stays black in every mode, as part of the notch.")
            }

            Section("Island") {
                ValueSlider(title: "Glow intensity", value: $settings.glowIntensity, range: 0.1...1) { "\(Int($0 * 100))%" }
                DetailToggle(title: "Reactive glow",
                             detail: "The glow follows what your Mac is doing: dimmer when idle, breathing with music, a soft pulse while an AI agent works, green when something finishes or the charger changes, amber for low battery, calmer during Focus.",
                             isOn: $settings.reactiveIsland)
                Picker("Size when open", selection: $settings.islandSize) {
                    ForEach(IslandSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Animations", selection: $settings.animationStyle) {
                    ForEach(AnimationStyle.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                LabeledContent {
                    Button("Edit Home Screen…") { AppCommands.openHomeEditor?() }
                        .disabled(AppCommands.openHomeEditor == nil || !settings.isFeatureEnabled(.home))
                } label: {
                    Text("Liquid Glass")
                    Caption("Frosted glass widgets with their own Dark, Light or System look. In the Home Screen editor: Appearance › Widget style › Glass, then Glass appearance. Saved with each layout.")
                }
            } header: {
                Text("Liquid Glass")
            }

            Section {
                ValueSlider(title: "Distance from top", value: $settings.floatingIslandOffset, range: 0...40, step: 1) { "\(Int($0)) pt" }
            } header: {
                Text("Macs without a notch")
            } footer: {
                Caption("On these Macs FOXNOTCH shows a floating island at the top centre of the screen.")
            }
        }
        .formStyle(.grouped)
    }
}

/// One of the Light / Dark / System choices, drawn as a small window
/// preview like System Settings › Appearance.
struct AppearanceTile: View {
    let mode: AppearanceMode
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(spacing: 6) {
                preview
                    .frame(width: 66, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(isSelected ? Theme.purple : Color.secondary.opacity(hovering ? 0.6 : 0.3),
                                          lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(mode.title)
                    .font(.caption)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var preview: some View {
        switch mode {
        case .light: MiniWindow(dark: false)
        case .dark: MiniWindow(dark: true)
        case .system:
            ZStack {
                MiniWindow(dark: false)
                MiniWindow(dark: true)
                    .mask(alignment: .trailing) { Rectangle().frame(width: 33) }
            }
        }
    }
}

private struct MiniWindow: View {
    let dark: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: dark ? [Color(white: 0.16), Color(white: 0.1)] : [Color(white: 0.93), Color(white: 0.85)],
                           startPoint: .top, endPoint: .bottom)
            RoundedRectangle(cornerRadius: 3)
                .fill(dark ? Color(white: 0.24) : .white)
                .frame(width: 46, height: 28)
                .offset(x: 10, y: 10)
            HStack(spacing: 2) {
                ForEach(0..<3) { _ in Circle().fill(Color.secondary.opacity(0.5)).frame(width: 3, height: 3) }
            }
            .offset(x: 13, y: 13)
            Capsule()
                .fill(Theme.purple)
                .frame(width: 22, height: 4)
                .offset(x: 13, y: 22)
        }
    }
}

// MARK: - Home Screen

private struct HomeScreenSettingsView: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { settings.isFeatureEnabled(.home) },
                    set: { settings.setFeature(.home, enabled: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show the home screen")
                        Caption("What the island shows when nothing else is going on: clock, calendar, battery, the fox and more.")
                    }
                }
            }
            Section {
                LabeledContent {
                    Button("Edit Home Screen…") { AppCommands.openHomeEditor?() }
                        .disabled(AppCommands.openHomeEditor == nil || !settings.isFeatureEnabled(.home))
                } label: {
                    Text("Widgets and layout")
                    Caption("Add widgets from the gallery, drag them anywhere, resize from the corner, layer them, and pick a look. Changes are a draft with undo and redo until you save; Reset Layout… brings back the FOXNOTCH layout.")
                }
            } footer: {
                Caption("Apple's own widgets (WidgetKit) can't be placed in other apps on macOS, so the home screen offers FOXNOTCH widgets for the same things.")
            }

            ViewOrderSection(settings: settings, registry: registry)
        }
        .formStyle(.grouped)
    }
}

// MARK: - FOX Companion

private struct FoxSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                DetailToggle(title: "Show the fox",
                             detail: "A little fox to the right of the notch. It roams, naps, and reacts to what your Mac is doing.",
                             isOn: $settings.foxCompanionEnabled)
                DetailToggle(title: "Pause the fox",
                             detail: "It stays where it is, holding still, and doesn't react until you resume it. Also in the fox's right-click menu.",
                             isOn: $settings.foxAnimationsPaused)
                    .disabled(!settings.foxCompanionEnabled)
                DetailToggle(title: "Say hello when FOXNOTCH starts",
                             detail: "A short greeting once per launch, never when the island opens or closes.",
                             isOn: $settings.foxGreetingEnabled)
                    .disabled(!settings.foxCompanionEnabled)
            }

            Section {
                Picker("Personality", selection: $settings.foxPersonality) {
                    ForEach(FoxPersonality.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Caption(settings.foxPersonality.detail)
                Picker("Animation", selection: $settings.foxIntensity) {
                    ForEach(FoxIntensity.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Caption("Calm moves less and draws fewer frames, which also saves battery. Lively wanders more.")
                Picker("When nothing's happening", selection: $settings.foxIdleStyle) {
                    ForEach(FoxIdleStyle.allCases) { Text($0.title).tag($0) }
                }
                Caption(settings.foxIdleStyle == .awake
                        ? "The fox never naps; it sits and looks around instead."
                        : "It naps after a quiet spell, and curls up when you've been away from the keyboard and mouse for \(Int((settings.foxIdleStyle.awayDelay ?? 0) / 60)) min. It wakes when something happens.")
                DetailToggle(title: "Speech bubbles",
                             detail: "Short words beside the fox (greetings, “Done!”, battery). Off: just a symbol. Critical battery always speaks.",
                             isOn: $settings.foxBubbles)
            } header: {
                Text("Personality")
            }
            .disabled(!settings.foxCompanionEnabled)

            Section {
                ForEach(FoxReactionCategory.allCases) { category in
                    Toggle(isOn: Binding(
                        get: { settings.isFoxReactionEnabled(category) },
                        set: { settings.setFoxReaction(category, enabled: $0) }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.title)
                                Caption(category.detail)
                            }
                        } icon: {
                            Image(systemName: category.symbolName)
                                .foregroundStyle(Theme.purple)
                        }
                    }
                }
            } header: {
                Text("Reactions")
            } footer: {
                Caption("The fox reacts to real events only. Critical battery always comes first; small, repeated changes (holding a volume key) give one reaction, and AI agents get a reaction now and then, not every turn. The fox never takes clicks or typing away from other apps.")
            }
            .disabled(!settings.foxCompanionEnabled)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Island behaviour

private struct IslandSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Open when the pointer moves over the island", isOn: $settings.expandOnHover)
                ValueSlider(title: "Close after the pointer leaves", value: $settings.collapseDelay, range: 0...2, step: 0.1) {
                    "\(Int(($0 * 1000).rounded())) ms"
                }
            } header: {
                Text("Pointer")
            } footer: {
                if !settings.expandOnHover {
                    Caption("Click the island to open it.")
                }
            }

            Section {
                LabeledContent("Move between views") {
                    Text("Two-finger swipe, ← →, or the dots")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Close") {
                    Text("Move the pointer away, click outside, or Esc")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Navigation")
            } footer: {
                Caption("Swipes follow your scroll direction, like pages in Safari, and stop at the first and last view. Every view is in the island's Apps button; pick any of them as the view it opens on in Personalisation.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Features

private struct FeatureSettingsView: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry

    var body: some View {
        Form {
            Section {
                ForEach(registry.all, id: \.id) { feature in
                    Toggle(isOn: Binding(
                        get: { settings.isFeatureEnabled(feature.id) },
                        set: { settings.setFeature(feature.id, enabled: $0) }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title)
                                Caption(feature.summary)
                            }
                        } icon: {
                            Image(systemName: feature.symbolName)
                                .foregroundStyle(Theme.purple)
                        }
                    }
                }
            } footer: {
                Caption("Switched-off features stop completely and use no resources.")
            }

        }
        .formStyle(.grouped)
    }
}

// MARK: - Keyboard shortcuts

private struct ShortcutSettingsView: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry
    let hotKeys: HotKeyManager

    var body: some View {
        Form {
            Section {
                shortcutRow("Open or close the island", action: .toggleIsland)
                ForEach(registry.all, id: \.id) { feature in
                    shortcutRow("Open \(feature.title)", action: .open(feature.id))
                }
            } footer: {
                HStack {
                    Caption("Click a shortcut, then press the keys. Delete clears it.")
                    Spacer()
                    Button("Restore Defaults") { settings.resetShortcuts() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ title: String, action: ShortcutAction) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                ShortcutRecorder(shortcut: Binding(
                    get: { settings.shortcuts[action] },
                    set: { newValue in
                        var all = settings.shortcuts
                        if let newValue {
                            // One shortcut can only do one thing.
                            for (other, existing) in all where existing == newValue && other != action {
                                all[other] = nil
                            }
                        }
                        all[action] = newValue
                        settings.shortcuts = all
                    }
                ))
                if hotKeys.unavailable.contains(action) {
                    Text("In use by another app")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        } label: {
            Text(title)
        }
    }
}

// MARK: - Permissions

private struct PermissionsSettingsView: View {
    var body: some View {
        Form {
            Section {
                PermissionRows()
            } footer: {
                Text("FOXNOTCH has no account, no analytics and no server. Calendar content never leaves your Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Every permission FOXNOTCH can ask for, with its live status and a
/// button to grant it or open System Settings. Used by Settings › Privacy
/// & Permissions and by the welcome.
struct PermissionRows: View {
    @State private var calendar = Permissions.calendar
    @State private var bluetooth = Permissions.bluetooth
    @State private var accessibility = Permissions.accessibility
    @State private var location = Permissions.location
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            PermissionRow(
                symbol: "calendar", title: "Calendars",
                detail: "Shows your upcoming events. Read on this Mac only.",
                status: calendar,
                actionTitle: calendar == .notDetermined ? "Allow…" : "Open Settings"
            ) {
                if calendar == .notDetermined {
                    Task {
                        _ = await Permissions.requestCalendar()
                        calendar = Permissions.calendar
                    }
                } else {
                    Permissions.openCalendarSettings()
                }
            }
            PermissionRow(
                symbol: "speaker.wave.2", title: "Accessibility",
                detail: "Only to handle the volume and brightness keys, so they show in the island instead of the macOS indicators. Nothing else is read.",
                status: accessibility,
                actionTitle: accessibility == .notDetermined ? "Allow…" : "Open Settings"
            ) {
                Permissions.requestOrOpenAccessibility()
                accessibility = Permissions.accessibility
            }
            PermissionRow(
                symbol: "dot.radiowaves.left.and.right", title: "Bluetooth",
                detail: "Shows devices connecting and disconnecting. macOS asks when Bluetooth events are on.",
                status: bluetooth,
                actionTitle: "Open Settings", action: Permissions.openBluetoothSettings
            )
            PermissionRow(
                symbol: "wifi", title: "Location (optional)",
                detail: "Only so macOS reveals the Wi-Fi network name. FOXNOTCH never uses your location.",
                status: location,
                actionTitle: location == .notDetermined ? "Allow…" : "Open Settings"
            ) {
                if location == .notDetermined {
                    Permissions.requestLocation()
                } else {
                    Permissions.openLocationSettings()
                }
            }
            PermissionRow(
                symbol: "music.note", title: "Automation",
                detail: "Lets FOXNOTCH get artwork and control playback in Music and Spotify. macOS asks the first time.",
                status: nil,
                actionTitle: "Open Settings", action: Permissions.openAutomationSettings
            )
        }
        .onReceive(timer) { _ in
            calendar = Permissions.calendar
            bluetooth = Permissions.bluetooth
            location = Permissions.location
            accessibility = Permissions.accessibility
        }
    }
}

struct PermissionRow: View {
    /// Allowed green, not allowed orange, not asked yet grey.
    static func color(_ status: Permissions.Status) -> Color {
        switch status {
        case .granted: .green
        case .denied, .limited: .orange
        case .notDetermined: .secondary
        }
    }

    let symbol: String
    let title: String
    let detail: String
    let status: Permissions.Status?
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.purple)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).fontWeight(.medium)
                    if let status {
                        Text(status.title)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Self.color(status).opacity(0.2)))
                            .foregroundStyle(Self.color(status))
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(actionTitle, action: action)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - About

private struct AboutSettingsView: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry
    let updates: UpdateManager
    @State private var confirmingReset = false
    @State private var didReset = false

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    // The FOXNOTCH logo, as the app icon, with its purple glow.
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 96, height: 96)
                        .shadow(color: Theme.purple.opacity(0.45), radius: 18)
                    Text(AppIdentity.displayName)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("Your Mac. Your Island.")
                        .font(.title3)
                        .foregroundStyle(Theme.purple)
                    HStack(spacing: 6) {
                        Text("Version \(updates.displayVersion)")
                            .foregroundStyle(.secondary)
                        ChannelBadge()
                    }
                    Text("Free and open source under the MIT License.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section("Software Update") {
                Toggle(isOn: $settings.autoCheckForUpdates) {
                    Text("Keep FOXNOTCH up to date automatically")
                    Caption("Downloads new versions from GitHub and installs them when FOXNOTCH restarts.")
                }
                LabeledContent {
                    if case .ready = updates.state {
                        Button("Restart to Update") { updates.restartToUpdate() }
                    } else {
                        Button("Check Now") {
                            Task { await updates.check(userInitiated: true) }
                        }
                        .disabled(updates.isBusy)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("FOXNOTCH \(updates.displayVersion)")
                        ChannelBadge()
                    }
                    Caption(updateStatus)
                }
            }

            Section("Support") {
                if let repo = updates.repository, let url = URL(string: "https://github.com/\(repo)") {
                    LabeledContent("Source and issues") { Link("github.com/\(repo)", destination: url) }
                }
                LabeledContent {
                    Button("Show Welcome…") { AppCommands.openOnboarding() }
                } label: {
                    Text("Welcome and setup guide")
                    Caption("The first-launch tour, permissions and island setup.")
                }
            }

            Section {
                LabeledContent {
                    Button("Restore Default Layout") {
                        withAnimation(.smooth(duration: 0.24)) { settings.resetFeatureOrder() }
                    }
                    .disabled(settings.featureOrder.isEmpty)
                } label: {
                    Text("Order of views")
                    Caption("Puts the Apps tiles, header buttons and swiping back in FOXNOTCH's order.")
                }
                LabeledContent {
                    Button("Reset All Settings…", role: .destructive) { confirmingReset = true }
                } label: {
                    Text("All settings")
                    Caption(didReset ? "Every setting is back to its default."
                            : "Puts every preference in Settings back to how FOXNOTCH first starts.")
                }
            } header: {
                Text("Reset")
            } footer: {
                Caption("Kept: your home screen layouts (they have their own Reset Layout… in the Home Screen editor), API keys, agent connections, a running Focus session and macOS permissions. The welcome isn't shown again.")
            }
            .confirmationDialog("Reset all settings?", isPresented: $confirmingReset) {
                Button("Reset All Settings", role: .destructive) {
                    withAnimation(.smooth(duration: 0.24)) {
                        settings.resetAll()
                        didReset = true
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every preference, including appearance, notifications, shortcuts, features and the view order, returns to its default. This can't be undone.")
            }
        }
        .formStyle(.grouped)
    }

    private var notConfiguredText: String {
        AppIdentity.isStable ? "Available once FOXNOTCH is published on GitHub."
            : "This build is updated by building it again on this Mac; it never downloads updates."
    }

    private var updateStatus: String {
        switch updates.state {
        case .checking: return "Checking…"
        case .upToDate: return "You have the latest version."
        case .available(let version, _): return "Version \(version) is available."
        case .downloading(let version): return "Downloading version \(version)…"
        case .ready(let version): return "Version \(version) is ready to install."
        case .failed: return "The last check failed."
        case .notConfigured: return notConfiguredText
        case .idle:
            if updates.repository == nil { return notConfiguredText }
            if let date = updates.lastChecked { return "Last checked \(date.formatted(.relative(presentation: .named)))." }
            return "Not checked yet."
        }
    }
}
