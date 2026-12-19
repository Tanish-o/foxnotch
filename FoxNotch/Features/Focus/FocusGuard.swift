import AppKit

/// Distraction control during focus sessions (Settings › Focus; off by
/// default; DECISIONS A49). Only public APIs, and only what they can do:
///
/// - Apps: `NSRunningApplication.hide()` / `unhide()` (no permission).
///   Distracting apps can be hidden when focus begins; when one comes
///   forward, strict mode hides it again, flexible mode only reminds. A
///   hidden app keeps running and can still post notifications: FOXNOTCH
///   never quits or blocks apps, and says "hidden", never "blocked".
/// - Notifications, calls, messages, contacts: macOS lets no app silence
///   other apps' notifications. A profile can run the user's own Shortcuts
///   (typically "Set Focus") at the start and end, through
///   `/usr/bin/shortcuts`; the macOS Focus then applies its own rules
///   (allowed people, apps, calls). Without one, nothing is silenced.
/// - Websites: no public API lets an app block sites in other browsers;
///   not offered.
///
/// No polling: one workspace notification while engaged.
@MainActor
final class FocusGuard {
    /// A short message for the island: title, subtitle.
    var onNotice: ((String, String?) -> Void)?

    private(set) var engagedSession: UUID?
    private var profile: FocusProfile?
    private var observer: NSObjectProtocol?
    /// Processes FOXNOTCH hid, to show again at the end.
    private var hidden: Set<pid_t> = []
    /// Apps already reminded about this session (flexible mode).
    private var reminded: Set<String> = []

    /// Starts applying `profile` for the focus session `session`. Already
    /// engaged for it (e.g. after a pause): nothing changes.
    func engage(session: UUID, profile: FocusProfile, isNewStart: Bool) {
        guard engagedSession != session else { return }
        release()
        engagedSession = session
        self.profile = profile
        if profile.hideOnStart {
            for app in NSWorkspace.shared.runningApplications
            where app.activationPolicy == .regular && !app.isHidden && profile.isDistraction(app.bundleIdentifier) {
                if app.hide() { hidden.insert(app.processIdentifier) }
            }
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if let app { self?.activated(app) } }
        }
        // Not again when FOXNOTCH relaunches mid-session.
        if isNewStart { Self.runShortcut(profile.startShortcut) { [weak self] in self?.shortcutFailed($0) } }
    }

    /// Stops applying the profile; shows hidden apps again if the profile
    /// asks, and runs its end Shortcut (`sessionEnded` false: FOXNOTCH is
    /// only being switched off, so the macOS Focus is left as it is).
    func release(sessionEnded: Bool = true) {
        guard engagedSession != nil else { return }
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        if let profile {
            if profile.restoreApps {
                for pid in hidden {
                    if let app = NSRunningApplication(processIdentifier: pid), app.isHidden { app.unhide() }
                }
            }
            if sessionEnded { Self.runShortcut(profile.endShortcut) { [weak self] in self?.shortcutFailed($0) } }
        }
        hidden = []
        reminded = []
        profile = nil
        engagedSession = nil
    }

    private func activated(_ app: NSRunningApplication) {
        guard let profile, app.activationPolicy == .regular, profile.isDistraction(app.bundleIdentifier) else { return }
        let name = app.localizedName ?? "This app"
        switch profile.strictness {
        case .strict:
            guard app.hide() else { return }
            hidden.insert(app.processIdentifier)
            onNotice?("\(name) hidden", "Not part of \(profile.name) · back when focus ends")
        case .flexible:
            guard let id = app.bundleIdentifier, reminded.insert(id).inserted else { return }
            onNotice?("\(name) is a distraction", "\(profile.name) is on · stay with it")
        }
    }

    private func shortcutFailed(_ name: String) {
        onNotice?("Shortcut didn't run", "“\(name)” — check it in the Shortcuts app")
    }

    // MARK: Shortcuts

    private static let shortcutsTool = URL(fileURLWithPath: "/usr/bin/shortcuts")

    /// Runs a Shortcut by name, off the main thread; `failed` on the main
    /// actor if it didn't finish successfully.
    static func runShortcut(_ name: String, failed: @escaping @MainActor (String) -> Void) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let process = Process()
        process.executableURL = shortcutsTool
        process.arguments = ["run", name]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let ok = process.terminationStatus == 0
            Task { @MainActor in if !ok { failed(name) } }
        }
        do {
            try process.run()
        } catch {
            Log.app.error("Focus: couldn't run the Shortcut: \(error.localizedDescription, privacy: .public)")
            Task { @MainActor in failed(name) }
        }
    }
}
