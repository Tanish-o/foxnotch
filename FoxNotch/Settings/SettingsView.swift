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
    case general, appearance, homeScreen
    case fox, island, features, systemEvents, activities
    case shortcuts, permissions
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .homeScreen: "Home Screen"
        case .fox: "FOX Companion"
        case .island: "Island"
        case .features: "Features"
        case .systemEvents: "System Events"
        case .activities: "Activities"
        case .shortcuts: "Keyboard Shortcuts"
        case .permissions: "Privacy & Permissions"
        case .about: "About FOXNOTCH"
        }
    }

    var symbolName: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "circle.lefthalf.filled"
        case .homeScreen: "square.grid.2x2.fill"
        case .fox: "pawprint.fill"
        case .island: "capsule.fill"
        case .features: "puzzlepiece.extension.fill"
        case .systemEvents: "bell.badge.fill"
        case .activities: "bolt.fill"
        case .shortcuts: "keyboard.fill"
        case .permissions: "hand.raised.fill"
        case .about: "info"
        }
    }

    /// Icon tile colour, as System Settings gives each pane its own.
    var color: Color {
        switch self {
        case .general: .gray
        case .appearance: Color(red: 0.2, green: 0.2, blue: 0.25)
        case .homeScreen: .blue
        case .fox: .orange
        case .island: Theme.purple
        case .features: .indigo
        case .systemEvents: .red
        case .activities: .green
        case .shortcuts: .gray
        case .permissions: .blue
        case .about: .gray
        }
    }

    /// Sidebar groups, separated by a gap.
    static let groups: [[SettingsPane]] = [
        [.general, .appearance, .homeScreen],
        [.fox, .island, .features, .systemEvents, .activities],
        [.shortcuts, .permissions],
        [.about],
    ]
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

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { selection }, set: { if let pane = $0 { selection = pane } })) {
                ForEach(SettingsPane.groups.indices, id: \.self) { index in
                    Section {
                        ForEach(SettingsPane.groups[index]) { pane in
                            Label {
                                Text(pane.title)
                            } icon: {
                                SettingsIcon(pane: pane)
                            }
                            .tag(pane)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail(for: selection)
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 700, minHeight: 480)
        .tint(Theme.purple)
        .onChange(of: selection, initial: true) { _, pane in paneChanged(pane) }
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        let settings = context.settings
        switch pane {
        case .general: GeneralSettingsView(settings: settings, updates: context.updates)
        case .appearance: AppearanceSettingsView(settings: settings)
        case .homeScreen: HomeScreenSettingsView(settings: settings, registry: context.registry)
        case .fox: FoxSettingsView(settings: settings)
        case .island: IslandSettingsView(settings: settings)
        case .features: FeatureSettingsView(settings: settings, registry: context.registry)
        case .systemEvents: SystemEventsSettingsView(settings: settings)
        case .activities: ActivitiesSettingsView(settings: settings)
        case .shortcuts: ShortcutSettingsView(settings: settings, registry: context.registry, hotKeys: context.hotKeys)
        case .permissions: PermissionsSettingsView()
        case .about: AboutSettingsView(updates: context.updates)
        }
    }
}

/// A row's secondary explanation, in System Settings' caption style.
private struct Caption: View {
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
private struct DetailToggle: View {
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
                    Button("Quit FOXNOTCH") { NSApp.terminate(nil) }
                } label: {
                    Text("Quit")
                    Caption("FOXNOTCH stops until you open it again (or at your next login, if it opens at login).")
                }
            }

            Section("Software Update") {
                Toggle("Check for updates automatically", isOn: $settings.autoCheckForUpdates)
                LabeledContent {
                    Button("Check Now") {
                        Task { await updates.check(userInitiated: true) }
                    }
                    .disabled(updates.state == .checking)
                } label: {
                    HStack(spacing: 6) {
                        Text("FOXNOTCH \(updates.displayVersion)")
                        ChannelBadge()
                    }
                    Caption(updateStatus)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = LoginItem.isEnabled
            needsApproval = LoginItem.needsApproval
        }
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
        case .failed: return "The last check failed."
        case .notConfigured: return notConfiguredText
        case .idle:
            if updates.repository == nil { return notConfiguredText }
            if let date = updates.lastChecked { return "Last checked \(date.formatted(.relative(presentation: .named)))." }
            return "Not checked yet."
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
                Picker("Size when open", selection: $settings.islandSize) {
                    ForEach(IslandSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Animations", selection: $settings.animationStyle) {
                    ForEach(AnimationStyle.allCases) { Text($0.title).tag($0) }
                }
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
private struct AppearanceTile: View {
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
                    Caption("Add widgets from the gallery, drag them anywhere, resize from the corner, and pick a look.")
                }
            } footer: {
                Caption("Apple's own widgets (WidgetKit) can't be placed in other apps on macOS, so the home screen offers FOXNOTCH widgets for the same things.")
            }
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
                Caption("The fox reacts to real events only. Critical battery always comes first; small, repeated changes (holding a volume key) give one reaction.")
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

            Section("Calendar") {
                Stepper("Look ahead \(settings.calendarDaysAhead) day\(settings.calendarDaysAhead == 1 ? "" : "s")",
                        value: $settings.calendarDaysAhead, in: 1...14)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - System events

private struct SystemEventsSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                ForEach(SystemEventKind.allCases) { kind in
                    Toggle(isOn: Binding(
                        get: { settings.isSystemEventEnabled(kind) },
                        set: { settings.setSystemEvent(kind, enabled: $0) }
                    )) {
                        Label(kind.title, systemImage: kind.symbolName)
                    }
                }
            } header: {
                Text("Show in the island")
            } footer: {
                Caption("The island briefly shows these changes, then returns to what it was showing. Bluetooth asks for permission the first time. Wi-Fi network names need Location access (Privacy & Permissions).")
            }

            Section {
                DetailToggle(title: "Show volume only in FOXNOTCH",
                             detail: "FOXNOTCH handles the volume keys so the macOS volume indicator doesn't appear. Needs Accessibility.",
                             isOn: $settings.replaceVolumeIndicator)
                    .disabled(!settings.isSystemEventEnabled(.volume))
                DetailToggle(title: "Show brightness only in FOXNOTCH",
                             detail: "FOXNOTCH handles the brightness keys so the macOS Display indicator doesn't appear. Needs Accessibility.",
                             isOn: $settings.replaceBrightnessIndicator)
                    .disabled(!settings.isSystemEventEnabled(.brightness))
            } header: {
                Text("Replace macOS indicators")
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
    @State private var calendar = Permissions.calendar
    @State private var bluetooth = Permissions.bluetooth
    @State private var accessibility = Permissions.accessibility
    @State private var location = Permissions.location
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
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
                    actionTitle: accessibility == .granted ? "Open Settings" : "Allow…"
                ) {
                    if accessibility == .granted {
                        Permissions.openAccessibilitySettings()
                    } else {
                        Permissions.requestAccessibility()
                        Permissions.openAccessibilitySettings()
                    }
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
            } footer: {
                Text("FOXNOTCH has no account, no analytics and no server. Calendar content never leaves your Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in
            calendar = Permissions.calendar
            bluetooth = Permissions.bluetooth
            location = Permissions.location
            accessibility = Permissions.accessibility
        }
    }
}

private struct PermissionRow: View {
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
                            .background(Capsule().fill(status == .granted ? Color.green.opacity(0.2) : Color.orange.opacity(0.2)))
                            .foregroundStyle(status == .granted ? .green : .orange)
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
    let updates: UpdateManager

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            // The FOXNOTCH logo, as the app icon, with its purple glow.
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 128, height: 128)
                .shadow(color: Theme.purple.opacity(0.45), radius: 22)
            Text(AppIdentity.displayName)
                .font(.system(size: 26, weight: .bold, design: .rounded))
            Text("Your Mac. Your Island.")
                .font(.title3)
                .foregroundStyle(Theme.purple)
            HStack(spacing: 6) {
                Text("Version \(updates.displayVersion)")
                    .foregroundStyle(.secondary)
                ChannelBadge()
            }
            if let repo = updates.repository, let url = URL(string: "https://github.com/\(repo)") {
                Link("github.com/\(repo)", destination: url)
            }
            Text("Free and open source under the MIT License.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
