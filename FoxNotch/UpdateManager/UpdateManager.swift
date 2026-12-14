import AppKit
import Observation

/// Checks GitHub Releases for a newer version.
///
/// Only one request is made: `GET api.github.com/repos/<repo>/releases/latest`.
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
        case failed(String)
        case notConfigured
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var settings: AppSettings?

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
        let timer = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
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
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { return }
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
            lastChecked = .now
            UserDefaults.standard.set(lastChecked, forKey: "lastUpdateCheck")

            let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if Self.isVersion(latest, newerThan: currentVersion), let page = URL(string: release.htmlURL) {
                state = .available(version: latest, url: page)
                offerUpdate(version: latest, notes: release.name, url: page)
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

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    private struct Release: Decodable {
        let tagName: String
        let htmlURL: String
        let name: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case name
        }
    }
}
