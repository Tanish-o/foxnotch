import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Focus: profiles (lengths, breaks, distraction rules), sounds
/// and alerts, the break screen's look, and what macOS lets FOXNOTCH do
/// about distractions (DECISIONS A49). The island keeps only the quick
/// actions; everything detailed is here.
struct FocusSettingsView: View {
    @Bindable var settings: AppSettings
    @State private var notificationsDenied = false
    @State private var confirmDelete = false
    @State private var shortcuts: [String] = []

    private var profile: FocusProfile { settings.focusProfile }

    var body: some View {
        Form {
            generalSection
            profileSection
            sessionSection
            distractionSection
            notificationSection
            alertsSection
        }
        .formStyle(.grouped)
        .task { await loadShortcuts() }
    }

    // MARK: Sections

    private var generalSection: some View {
        Section {
            DetailToggle(
                title: "Show the Focus timer",
                detail: "Start from Focus in the island's Apps. A ring and the time left sit beside the notch while a session runs; it keeps time by the clock, through app switches, sleep and relaunches.",
                isOn: Binding(get: { settings.isFeatureEnabled(.focus) }, set: { settings.setFeature(.focus, enabled: $0) })
            )
        }
    }

    private var profileSection: some View {
        Section {
            Picker("Profile", selection: Binding(get: { profile.id }, set: { settings.selectFocusProfile($0) })) {
                ForEach(settings.focusProfiles) { item in
                    Label(item.name, systemImage: item.symbol).tag(item.id)
                }
            }
            TextField("Name", text: Binding(
                get: { profile.name },
                set: { name in
                    let trimmed = String(name.prefix(30))
                    if !trimmed.trimmingCharacters(in: .whitespaces).isEmpty { update { $0.name = trimmed } }
                }
            ))
            HStack {
                Button("Duplicate") { settings.duplicateFocusProfile(profile.id) }
                Button("Delete…", role: .destructive) { confirmDelete = true }
                    .disabled(settings.focusProfiles.count <= 1)
                Spacer()
            }
            .confirmationDialog("Delete “\(profile.name)”?", isPresented: $confirmDelete) {
                Button("Delete Profile", role: .destructive) { settings.deleteFocusProfile(profile.id) }
            } message: {
                Text("Its lengths and app lists are removed. Another profile is used next.")
            }
        } header: {
            Text("Profile")
        } footer: {
            Caption("Each profile keeps its own lengths, breaks and distraction rules. Switch profiles here or from the island; changes apply to the next session.")
        }
    }

    private var sessionSection: some View {
        Section("Sessions & Breaks") {
            Stepper("Focus: \(profile.focusMinutes) min", value: field(\.focusMinutes), in: 1...180)
            Stepper("Short break: \(profile.shortBreakMinutes) min", value: field(\.shortBreakMinutes), in: 1...60)
            Stepper("Long break: \(profile.longBreakMinutes) min", value: field(\.longBreakMinutes), in: 1...90)
            Stepper("Long break after \(profile.rounds) focus sessions", value: field(\.rounds), in: 2...8)
            DetailToggle(title: "Start the next session automatically",
                         detail: "After focus, the break starts; after a break, focus starts.",
                         isOn: field(\.autoContinue))
            DetailToggle(title: "Full-screen breaks",
                         detail: "Breaks cover the screens with a blurred desktop and the countdown. End Break or Esc closes it early.",
                         isOn: field(\.breakScreen))
        }
    }

    private var distractionSection: some View {
        Section {
            DetailToggle(
                title: "Distraction control",
                detail: "During focus sessions, FOXNOTCH hides or flags the apps this profile lists. Off by default.",
                isOn: $settings.focusDistractionControl
            )
            if settings.focusDistractionControl {
                Picker("Mode", selection: field(\.strictness)) {
                    ForEach(FocusStrictness.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Caption(profile.strictness.explanation)
                FocusAppList(title: "Distracting apps", apps: field(\.blockedApps),
                             empty: "None. Add the apps that pull you away.")
                FocusAppList(title: "Allowed apps", apps: field(\.allowedApps),
                             empty: "Any app. If you add some, every other app counts as a distraction.")
                DetailToggle(title: "Hide distracting apps when focus begins",
                             detail: "Apps already open are hidden (they keep running).",
                             isOn: field(\.hideOnStart))
                DetailToggle(title: "Show them again when focus ends",
                             detail: "Only the apps FOXNOTCH hid, if they're still open.",
                             isOn: field(\.restoreApps))
            }
        } header: {
            Text("Distraction Control")
        } footer: {
            Caption("Hidden apps keep running and can still show notifications; FOXNOTCH never quits or blocks apps. Finder and System Settings are never hidden. Websites can't be blocked: macOS gives apps no way to do that in other browsers.")
        }
    }

    private var notificationSection: some View {
        Section {
            shortcutPicker("When focus starts, run", value: field(\.startShortcut))
            shortcutPicker("When focus ends, run", value: field(\.endShortcut))
            HStack {
                Button("Open Shortcuts") { open(bundleID: "com.apple.shortcuts") }
                Button("Open Focus Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Refresh") { Task { await loadShortcuts() } }
                Spacer()
            }
        } header: {
            Text("Notifications, Calls & Messages")
        } footer: {
            Caption("macOS doesn't let apps silence other apps' notifications. Instead, make two shortcuts in the Shortcuts app with “Set Focus” (for example Do Not Disturb on, then off) and pick them here. That macOS Focus then decides which calls, messages, people and apps get through, including browser notifications. Choose those in System Settings › Focus.")
        }
    }

    private var alertsSection: some View {
        Section("Sounds, Alerts & Look") {
            Toggle("Play a sound when a session ends", isOn: $settings.focusSound)
            DetailToggle(title: "Countdown ticks",
                         detail: "A soft tick in each of the last three seconds.",
                         isOn: $settings.focusCountdownSound)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Also send a macOS notification", isOn: Binding(
                    get: { settings.focusSystemNotifications },
                    set: { on in
                        guard on else { settings.focusSystemNotifications = false; return }
                        FocusNotifier.requestAuthorization { granted in
                            settings.focusSystemNotifications = granted
                            notificationsDenied = !granted
                        }
                    }
                ))
                Caption(notificationsDenied
                        ? "macOS didn't allow notifications from FOXNOTCH. Allow them in System Settings › Notifications."
                        : "One notification when a session or timer ends, in Notification Centre too.")
            }
            Picker("Break screen", selection: $settings.focusBreakStyle) {
                ForEach(FocusBreakStyle.allCases) { Text($0.title).tag($0) }
            }
        }
    }

    // MARK: Helpers

    private func update(_ change: (inout FocusProfile) -> Void) {
        settings.updateFocusProfile(profile.id, change)
    }

    /// A binding to one field of the selected profile.
    private func field<T>(_ keyPath: WritableKeyPath<FocusProfile, T>) -> Binding<T> {
        Binding(get: { profile[keyPath: keyPath] }, set: { value in update { $0[keyPath: keyPath] = value } })
    }

    private func shortcutPicker(_ title: String, value: Binding<String>) -> some View {
        Picker(title, selection: value) {
            Text("Nothing").tag("")
            ForEach(choices(including: value.wrappedValue), id: \.self) { Text($0).tag($0) }
        }
    }

    /// The user's shortcuts, plus a saved one no longer listed (shown, so
    /// the choice isn't silently dropped).
    private func choices(including saved: String) -> [String] {
        saved.isEmpty || shortcuts.contains(saved) ? shortcuts : shortcuts + [saved]
    }

    private func loadShortcuts() async {
        shortcuts = await FocusShortcuts.list()
    }

    private func open(bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// The user's Shortcuts by name, read with Apple's `shortcuts` command.
enum FocusShortcuts {
    static func list() async -> [String] {
        await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let names = String(decoding: data, as: UTF8.self)
                .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }.value
    }
}

/// A list of apps with icons; add from the running apps or the
/// Applications folder.
private struct FocusAppList: View {
    let title: String
    @Binding var apps: [FocusApp]
    let empty: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Menu("Add") {
                    ForEach(runningApps) { app in
                        Button(app.name) { add(app) }
                    }
                    if !runningApps.isEmpty { Divider() }
                    Button("Choose…") { choose() }
                }
                .fixedSize()
            }
            if apps.isEmpty {
                Caption(empty)
            } else {
                ForEach(apps) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: icon(app.bundleID))
                            .resizable()
                            .frame(width: 18, height: 18)
                        Text(app.name)
                        Spacer()
                        Button {
                            apps.removeAll { $0.bundleID == app.bundleID }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(app.name)")
                    }
                }
            }
        }
    }

    /// Open apps with a Dock icon, not already listed.
    private var runningApps: [FocusApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { FocusApp(bundleID: $0, name: app.localizedName ?? $0) } }
            .filter { app in !apps.contains(app) && app.bundleID != Bundle.main.bundleIdentifier
                && !FocusProfile.neverDistracting.contains(app.bundleID) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func add(_ app: FocusApp) {
        guard !apps.contains(where: { $0.bundleID == app.bundleID }) else { return }
        apps.append(app)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, !FocusProfile.neverDistracting.contains(id) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            add(FocusApp(bundleID: id, name: name))
        }
    }

    private func icon(_ bundleID: String) -> NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return NSWorkspace.shared.icon(for: .application)
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
