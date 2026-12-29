import Foundation
import Security

/// Installs a downloaded release in place of the running app.
///
/// The trust anchor is the app's own code signature: a download is installed
/// only if it satisfies the running app's designated requirement (same
/// identifier, same signing certificate or team). GitHub is only where the
/// file comes from; a disk image signed by anyone else is refused. Ad-hoc
/// signed builds (built from source) have no lasting identity to compare
/// with, so they can't install updates and are sent to the release page.
enum UpdateInstaller {
    /// A verified app, waiting on the same volume as the installed one.
    struct StagedUpdate: Equatable {
        let version: String
        let app: URL
        let folder: URL
    }

    enum InstallError: LocalizedError, Equatable {
        case diskImage
        case noApp
        case wrongVersion
        case signature

        var errorDescription: String? {
            switch self {
            case .diskImage: "The disk image couldn't be opened."
            case .noApp: "The download doesn't contain FOXNOTCH."
            case .wrongVersion: "The download isn't the expected version."
            case .signature: "The download isn't signed by the same developer as this copy."
            }
        }
    }

    // MARK: - Can this copy update itself?

    /// Nil when this copy can't replace itself: a development or ad-hoc
    /// build, or an app in a place it can't write to (the disk image, or
    /// where macOS runs an app that was never moved out of Downloads).
    static func requirementForSelfUpdate() -> SecRequirement? {
        #if DEBUG
        return nil
        #else
        let bundle = Bundle.main.bundleURL
        let files = FileManager.default
        guard !bundle.path.contains("/AppTranslocation/"),
              files.isWritableFile(atPath: bundle.path),
              files.isWritableFile(atPath: bundle.deletingLastPathComponent().path),
              !isAdHocSigned(bundle) else { return nil }
        return designatedRequirement(of: bundle)
        #endif
    }

    private static func staticCode(_ url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    /// True for ad-hoc and unsigned apps.
    static func isAdHocSigned(_ url: URL) -> Bool {
        var info: CFDictionary?
        guard let code = staticCode(url),
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let flags = (info as? [String: Any])?[kSecCodeInfoFlags as String] as? NSNumber else { return true }
        return SecCodeSignatureFlags(rawValue: flags.uint32Value).contains(.adhoc)
    }

    static func designatedRequirement(of url: URL) -> SecRequirement? {
        var requirement: SecRequirement?
        guard let code = staticCode(url),
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// The whole bundle is intact and meets `requirement`.
    static func isValid(_ app: URL, requirement: SecRequirement) -> Bool {
        guard let code = staticCode(app) else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    // MARK: - Download and check

    static func download(_ url: URL, version: String, replacing installed: URL,
                         requirement: SecRequirement) async throws -> StagedUpdate {
        var request = URLRequest(url: url)
        request.setValue("FOXNOTCH-Updater", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try await Task.detached(priority: .utility) {
            try stage(diskImage: file, version: version, replacing: installed, requirement: requirement)
        }.value
    }

    /// Copies the app out of the disk image and checks the copy, so what
    /// was checked is what gets installed.
    static func stage(diskImage: URL, version: String, replacing installed: URL,
                      requirement: SecRequirement) throws -> StagedUpdate {
        let files = FileManager.default
        let mount = files.temporaryDirectory.appending(path: "foxnotch-update-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: mount) }
        guard run("/usr/bin/hdiutil", ["attach", diskImage.path, "-readonly", "-nobrowse", "-noautoopen",
                                       "-mountpoint", mount.path]) else { throw InstallError.diskImage }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }

        guard let source = try files.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw InstallError.noApp }
        // On the installed app's volume, so the swap is a rename.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
        do {
            let app = folder.appending(path: installed.lastPathComponent, directoryHint: .isDirectory)
            try files.copyItem(at: source, to: app)
            guard isValid(app, requirement: requirement) else { throw InstallError.signature }
            // Read from the file: Bundle caches what it has loaded before.
            let plist = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
            guard plist?["CFBundleShortVersionString"] as? String == version else { throw InstallError.wrongVersion }
            return StagedUpdate(version: version, app: app, folder: folder)
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    // MARK: - Install

    /// Swaps the checked app in. If it fails, the installed app stays.
    static func install(_ update: StagedUpdate, replacing installed: URL) throws {
        defer { try? FileManager.default.removeItem(at: update.folder) }
        _ = try FileManager.default.replaceItemAt(installed, withItemAt: update.app, options: .usingNewMetadataOnly)
    }

    /// Opens the app again once this process has ended.
    static func relaunchAfterExit(_ app: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                             "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? process.run()
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
