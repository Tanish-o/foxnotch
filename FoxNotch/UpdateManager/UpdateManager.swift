import AppKit
import Observation

/// Keeps FOXNOTCH up to date from GitHub Releases: on by default, checked
/// once a day.
///
/// `GET api.github.com/repos/<repo>/releases/latest` says whether there is a
/// newer version; its disk image is then downloaded and checked by
/// `UpdateInstaller`, and installed on restart or when FOXNOTCH quits.
/// No personal data is sent. Checks are skipped until a repository is set in
/// Info.plist (`FNGitHubRepository`, e.g. "owner/foxnotch") and can be
/// switched off in Settings.
@MainActor
@Observable
final class UpdateManager {
    static let shared = UpdateManager()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, url: URL)
        case downloading(version: String)
        /// Downloaded and checked; installed on restart or quit.
        case ready(version: String)
        case failed(String)
        case notConfigured
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date

    @ObservationIgnored private var settings: AppSettings?
    @ObservationIgnored private var staged: UpdateInstaller.StagedUpdate?
    @ObservationIgnored private var relaunches = false

    var repository: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "FNGitHubRepository") as? String,
              !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }

    /// The version compared with releases (numeric, e.g. "1.0.0").
    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// The version shown to people (e.g. "1.1.0-beta.1" on a Beta build).
    var displayVersion: String { AppIdentity.versionLabel }

    func startAutomaticChecks(settings: AppSettings) {
        self.settings = settings
        // On the shared background clock (one timer for all slow checks).
        CoarseClock.shared.schedule("updates.check", every: 6 * 3600) { [weak self] in
            self?.checkIfDue()
        }
        // Give launch a moment before touching the network.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(30))
            self?.checkIfDue()
        }
    }

    private func checkIfDue() {
        guard settings?.autoCheckForUpdates == true, repository != nil else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 24 * 3600 { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        guard let repository else {
            state = .notConfigured
            if userInitiated {
                showAlert(title: "Update checks aren't set up yet",
                          message: "They become available once FOXNOTCH is published on GitHub.")
            }
            return
        }
        // One at a time; a check from the menu may arrive during another.
        guard !isBusy,
              let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { return }
        state = .checking

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FOXNOTCH-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            setLastChecked(.now)

            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if Self.isVersion(latest, newerThan: currentVersion), let page = URL(string: release.htmlURL) {
                await update(to: latest, release: release, page: page, userInitiated: userInitiated)
            } else {
                state = .upToDate
                if userInitiated {
                    showAlert(title: "FOXNOTCH is up to date", message: "Version \(currentVersion) is the latest.")
                }
            }
        } catch {
            state = .failed(error.localizedDescription)
            Log.updates.error("Update check failed: \(error.localizedDescription, privacy: .public)")
            if userInitiated {
                showAlert(title: "Couldn't check for updates", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Installing

    var isBusy: Bool {
        switch state {
        case .checking, .downloading: true
        default: false
        }
    }

    private func setLastChecked(_ date: Date?) {
        lastChecked = date
        UserDefaults.standard.set(date, forKey: "lastUpdateCheck")
    }

    /// Downloads and checks the new version, then offers to restart into it.
    /// Copies that can't replace themselves are sent to the release page.
    private func update(to version: String, release: Release, page: URL, userInitiated: Bool) async {
        if let staged, staged.version == version {
            state = .ready(version: version)
            // Asked once; after "Later" it installs when FOXNOTCH quits.
            if userInitiated { offerRestart(version: version) }
            return
        }
        state = .available(version: version, url: page)
        guard let requirement = UpdateInstaller.requirementForSelfUpdate(), let image = release.diskImage else {
            offerUpdate(version: version, notes: release.name, url: page)
            return
        }
        // With automatic updates off, only a check the user asked for gets
        // here, and nothing is downloaded without asking.
        if settings?.autoCheckForUpdates != true, !confirmDownload(version: version) { return }

        state = .downloading(version: version)
        do {
            let update = try await UpdateInstaller.download(image, version: version, replacing: Bundle.main.bundleURL,
                                                            requirement: requirement)
            if let staged { try? FileManager.default.removeItem(at: staged.folder) }
            staged = update
            state = .ready(version: version)
            offerRestart(version: version)
        } catch let error as UpdateInstaller.InstallError {
            // Trying again won't help, so the user decides.
            Log.updates.error("Update refused: \(error.localizedDescription, privacy: .public)")
            state = .available(version: version, url: page)
            offerUpdate(version: version, notes: error.localizedDescription, url: page)
        } catch {
            Log.updates.error("Update download failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
            setLastChecked(nil)   // Try again at the next background check.
            if userInitiated {
                showAlert(title: "Couldn't download the update", message: error.localizedDescription)
            }
        }
    }

    /// Quits, installs the waiting update and opens FOXNOTCH again.
    func restartToUpdate() {
        guard staged != nil else { return }
        relaunches = true
        NSApp.terminate(nil)
    }

    /// Call last on quit: puts a waiting update in place.
    func installWaitingUpdate() {
        guard let staged else { return }
        self.staged = nil
        let app = Bundle.main.bundleURL
        do {
            try UpdateInstaller.install(staged, replacing: app)
            Log.updates.info("Updated to \(staged.version, privacy: .public)")
        } catch {
            Log.updates.error("Update install failed: \(error.localizedDescription, privacy: .public)")
        }
        if relaunches { UpdateInstaller.relaunchAfterExit(app) }
    }

    /// Compares dotted numeric versions ("1.10.0" > "1.9.2").
    static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let lhs = a.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let rhs = b.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for index in 0..<max(lhs.count, rhs.count) {
            let x = index < lhs.count ? lhs[index] : 0
            let y = index < rhs.count ? rhs[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    private func offerUpdate(version: String, notes: String?, url: URL) {
        let alert = NSAlert()
        alert.messageText = "FOXNOTCH \(version) is available"
        alert.informativeText = "You have version \(currentVersion). \(notes ?? "")\nDownload the new version from GitHub and replace the app in Applications."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(url)
        }
    }

    private func confirmDownload(version: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "FOXNOTCH \(version) is available"
        alert.informativeText = "You have version \(currentVersion). Do you want to download and install it?"
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func offerRestart(version: String) {
        let alert = NSAlert()
        alert.messageText = "FOXNOTCH \(version) is ready"
        alert.informativeText = "Restart FOXNOTCH to finish updating. If you choose Later, it's installed the next time FOXNOTCH quits."
        alert.addButton(withTitle: "Restart Now")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { restartToUpdate() }
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let url: URL

            enum CodingKeys: String, CodingKey {
                case name
                case url = "browser_download_url"
            }
        }

        let tagName: String
        let htmlURL: String
        let name: String?
        let assets: [Asset]

        /// The release's disk image, if it has one.
        var diskImage: URL? {
            assets.first { $0.name.hasSuffix(".dmg") && $0.url.scheme == "https" && $0.url.host() == "github.com" }?.url
        }

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case name, assets
        }
    }
}
