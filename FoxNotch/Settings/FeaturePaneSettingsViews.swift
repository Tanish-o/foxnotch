import AppKit
import Combine
import SwiftUI

// Settings panes for single features (Music, Calendar, System
// Performance) and for Accessibility. Each says plainly what works, what
// doesn't and why, so nothing in the island looks like it should do more
// than it can.

/// The on/off switch for one feature, shared by the panes below.
private struct FeatureSwitch: View {
    @Bindable var settings: AppSettings
    let id: FeatureID
    let title: String
    let detail: String

    var body: some View {
        DetailToggle(title: title, detail: detail, isOn: Binding(
            get: { settings.isFeatureEnabled(id) },
            set: { settings.setFeature(id, enabled: $0) }
        ))
    }
}

/// A line with a status badge: Supported, Not supported, Unavailable…
private struct SupportRow: View {
    enum Support {
        case supported, unsupported, unavailable

        var title: String {
            switch self {
            case .supported: "Supported"
            case .unsupported: "Not supported"
            case .unavailable: "Unavailable"
            }
        }

        var color: Color {
            switch self {
            case .supported: .green
            case .unsupported, .unavailable: .secondary
            }
        }
    }

    let symbol: String
    let title: String
    let detail: String
    let support: Support

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.purple)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Caption(detail)
            }
            Spacer()
            Text(support.title)
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(support.color.opacity(0.18)))
                .foregroundStyle(support.color)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Music

struct MusicSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                FeatureSwitch(settings: settings, id: .music, title: "Show music in the island",
                              detail: "The player for what's playing: artwork, title, progress and controls.")
                DetailToggle(title: "Show what's playing around the notch",
                             detail: "The track beside the notch while the island is closed.",
                             isOn: Binding(
                                 get: { settings.isIndicatorEnabled(.music) },
                                 set: { settings.setIndicator(.music, enabled: $0) }
                             ))
                    .disabled(!settings.isFeatureEnabled(.music))
            }

            Section {
                SupportRow(symbol: "music.note", title: "Apple Music",
                           detail: "Track, artwork, progress, play/pause, next, previous, shuffle and repeat.", support: .supported)
                SupportRow(symbol: "music.note.list", title: "Spotify (the Mac app)",
                           detail: "Track, artwork, progress, play/pause, next, previous, shuffle and repeat.", support: .supported)
                SupportRow(symbol: "play.rectangle", title: "YouTube Music, and media in browsers",
                           detail: "macOS has no public API that lets one app read or control what another app or a web page is playing, so these aren't shown rather than guessed.",
                           support: .unsupported)
                SupportRow(symbol: "waveform", title: "Live audio levels",
                           detail: "Other apps' audio can't be measured through public APIs, so the visualizer follows play state, not the sound.",
                           support: .unavailable)
            } header: {
                Text("Players")
            }

            Section {
                LabeledContent {
                    Button("Open Settings") { Permissions.openAutomationSettings() }
                } label: {
                    Text("Automation")
                    Caption("FOXNOTCH talks to Music and Spotify through Automation. macOS asks the first time each app plays; if you said no, allow it under Privacy & Security › Automation.")
                }
            } header: {
                Text("Permission")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Calendar

struct CalendarSettingsView: View {
    @Bindable var settings: AppSettings
    @State private var status = Permissions.calendar

    var body: some View {
        Form {
            Section {
                FeatureSwitch(settings: settings, id: .calendar, title: "Show your calendar in the island",
                              detail: "Your next events with a countdown, from the calendars on this Mac (iCloud, Google, Exchange… as added in Calendar).")
                Stepper("Look ahead \(settings.calendarDaysAhead) day\(settings.calendarDaysAhead == 1 ? "" : "s")",
                        value: $settings.calendarDaysAhead, in: 1...14)
                    .disabled(!settings.isFeatureEnabled(.calendar))
            }

            Section {
                PermissionRow(
                    symbol: "calendar", title: "Calendars",
                    detail: statusDetail,
                    status: status,
                    actionTitle: status == .notDetermined ? "Allow…" : "Open Settings"
                ) {
                    if status == .notDetermined {
                        Task {
                            _ = await Permissions.requestCalendar()
                            status = Permissions.calendar
                        }
                    } else {
                        Permissions.openCalendarSettings()
                    }
                }
            } header: {
                Text("Permission")
            } footer: {
                Caption("Events are read on this Mac only and never stored or sent anywhere. Without access the island says so; it never shows sample events.")
            }
        }
        .formStyle(.grouped)
        .onAppear { status = Permissions.calendar }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = Permissions.calendar
        }
    }

    private var statusDetail: String {
        switch status {
        case .granted: "FOXNOTCH can read your events."
        case .limited: "Only adding events is allowed, so events can't be shown. Choose Full Access in System Settings."
        case .denied: "Not allowed. Turn on FOXNOTCH under Privacy & Security › Calendars."
        case .notDetermined: "macOS will ask once."
        }
    }
}

// MARK: - System Performance

struct SystemPerformanceSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                FeatureSwitch(settings: settings, id: .systemStats, title: "Show System Stats",
                              detail: "A live dashboard of CPU, GPU, memory, battery, network and storage, from its button in the island's header.")
                Picker("Update every", selection: Binding(
                    get: { SystemStatsManager.intervals.contains(settings.statsRefreshInterval) ? settings.statsRefreshInterval : 2 },
                    set: { settings.statsRefreshInterval = $0 }
                )) {
                    ForEach(SystemStatsManager.intervals, id: \.self) { seconds in
                        Text("\(Int(seconds)) second\(seconds == 1 ? "" : "s")").tag(seconds)
                    }
                }
                .disabled(!settings.isFeatureEnabled(.systemStats))
            } footer: {
                Caption("Readings are taken only while the dashboard (or a Home widget showing them) is on screen, so it costs nothing otherwise.")
            }

            Section {
                Toggle(isOn: $settings.saveEnergyInLowPowerMode) {
                    Text("Save energy in Low Power Mode")
                    Text("Animations run at a lower frame rate, and readings and background checks happen half as often.")
                }
                LabeledContent("Low Power Mode", value: EnergyMonitor.shared.isLowPowerModeOn ? "On" : "Off")
            } header: {
                Text("Energy")
            } footer: {
                Caption("Low Power Mode is in System Settings › Battery. Whatever is chosen here, animations stop while your displays are asleep, the screen saver runs or the Mac is locked.")
            }

            Section {
                SupportRow(symbol: "cpu", title: "CPU, GPU and memory", detail: "Usage, per-core load and memory pressure.", support: .supported)
                SupportRow(symbol: "battery.75percent", title: "Battery and power", detail: "Charge, cycle count, power draw and battery temperature.", support: .supported)
                SupportRow(symbol: "network", title: "Network and storage", detail: "Throughput, Wi-Fi and free space.", support: .supported)
                SupportRow(symbol: "thermometer.medium", title: "CPU and GPU temperature",
                           detail: "Only reachable through private interfaces. FOXNOTCH shows macOS's thermal state (nominal, fair, serious, critical) instead.",
                           support: .unavailable)
                SupportRow(symbol: "fan", title: "Fan speed and control",
                           detail: "macOS has no public interface for fans, and changing them could override Apple's thermal management.",
                           support: .unavailable)
            } header: {
                Text("What can be measured")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Accessibility

struct AccessibilitySettingsView: View {
    @Bindable var settings: AppSettings
    @State private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    @State private var increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    @State private var reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

    var body: some View {
        Form {
            Section {
                Picker("Animations", selection: $settings.animationStyle) {
                    ForEach(AnimationStyle.allCases) { Text($0.title).tag($0) }
                }
                systemRow("Reduce Motion", isOn: reduceMotion,
                          detail: "When on, the island crossfades between views instead of sliding, whatever is chosen above.")
                systemRow("Increase Contrast", isOn: increaseContrast,
                          detail: "When on, secondary text, borders and tracks in the island are drawn stronger.")
                systemRow("Reduce Transparency", isOn: reduceTransparency,
                          detail: "Settings and menus follow it; the island is already solid.")
                LabeledContent {
                    Button("Open Display Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Display") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } label: {
                    Caption("These three are macOS settings, in System Settings › Accessibility › Display.")
                }
            } header: {
                Text("Motion and Contrast")
            }

            Section {
                keyRow("Open or close the island", keys: "Its shortcut (Keyboard Shortcuts)")
                keyRow("Next / previous view", keys: "→  ←")
                keyRow("Close the island", keys: "Esc")
                Caption("The arrow keys and Esc work only while the island is open after you clicked it or opened it with its shortcut, and only for keys nothing inside the island used. Hovering never takes the keyboard from the app you're using.")
            } header: {
                Text("Keyboard")
            }

            Section {
                Caption("Every button in the island has a label. The open island has the actions \"Next view\" and \"Previous view\" (VO-Command-Space), and its page indicator can be adjusted by swiping up or down.")
                LabeledContent {
                    Button("Show Again") {
                        settings.navigationHintsShown = 0
                        settings.navigationHintLearned = false
                    }
                    .disabled(settings.navigationHintsShown == 0 && !settings.navigationHintLearned)
                } label: {
                    Text("Navigation tips")
                    Caption("The \"Swipe or press ← →\" tip in the island, shown for its first few openings.")
                }
            } header: {
                Text("VoiceOver and Tips")
            }
        }
        .formStyle(.grouped)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)) { _ in
            reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
    }

    private func systemRow(_ title: String, isOn: Bool, detail: String) -> some View {
        LabeledContent {
            Text(isOn ? "On" : "Off")
                .foregroundStyle(isOn ? Theme.purple : .secondary)
        } label: {
            Text(title)
            Caption(detail)
        }
    }

    private func keyRow(_ title: String, keys: String) -> some View {
        LabeledContent(title) {
            Text(keys)
                .font(.system(.body, design: .rounded).weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}
