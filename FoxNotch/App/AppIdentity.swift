import Foundation

/// The app's identity, in one place: bundle id, name, release channel,
/// version, where its files live and its own executable (to recognise the
/// hook and status-line entries it registers with AI agents).
///
/// The channel values come from Info.plist, set by the build configuration
/// (`Config/FoxNotch.xcconfig` for Stable; a separate configuration for
/// other channels), so two channels installed side by side never share
/// preferences, files, Keychain items or agent hooks.
enum AppIdentity {
    static let bundleID = Bundle.main.bundleIdentifier ?? "com.foxnotch.app"
    /// The product name shown in the UI.
    static let displayName = "FOXNOTCH"

    private static func info(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }

    /// "stable", or another channel's name.
    static let channel = info("FNChannel") ?? "stable"
    static var isStable: Bool { channel == "stable" }
    /// A small label shown beside the name for non-stable builds (e.g.
    /// "BETA"); nil for Stable.
    static let channelBadge = info("FNChannelBadge")
    /// This build's app name, unique per channel ("FOXNOTCH" for Stable).
    /// Used where two installed channels must not collide (agent hook
    /// blocks).
    static let appName = info("CFBundleDisplayName") ?? displayName

    /// The version as shown to people, e.g. "1.0.0" or "1.1.0-beta.1".
    static var versionLabel: String {
        info("FNVersionLabel") ?? info("CFBundleShortVersionString") ?? "0.0.0"
    }

    /// `~/Library/Application Support/<channel folder>`: `FoxNotch` for
    /// Stable.
    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: info("FNSupportFolder") ?? "FoxNotch", directoryHint: .isDirectory)
    }

    static var executablePath: String? { Bundle.main.executablePath }
    static var executableName: String { Bundle.main.executableURL?.lastPathComponent ?? "FoxNotch" }

    /// The executable AI agents should run for the status line and hooks:
    /// this channel's installed app when it exists, so the entries keep
    /// working when a development build (Xcode's DerivedData) moves or is
    /// cleaned.
    static var helperExecutablePath: String? {
        let installed = "/Applications/\(info("FNInstallName") ?? "FoxNotch").app/Contents/MacOS/\(executableName)"
        if FileManager.default.isExecutableFile(atPath: installed) { return installed }
        return Bundle.main.executablePath
    }
}
