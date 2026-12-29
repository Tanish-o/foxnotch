#if DEBUG
import Foundation

/// Checks for the updater: versions, release files, and a real update from a
/// disk image made of this build, in a scratch folder. No network. Run with
/// `--test-updates`.
@MainActor
enum UpdateSelfTest {
    private static var passed = 0
    private static var failed: [String] = []

    private static func check(_ condition: Bool, _ name: String) {
        if condition { passed += 1 } else { failed.append(name) }
    }

    static func runAll() -> Bool {
        versions()
        releases()
        do { try installs() } catch { failed.append("install: \(error)") }
        print("Update self-test: \(passed) passed, \(failed.count) failed")
        for name in failed { print("  FAILED: \(name)") }
        return failed.isEmpty
    }

    private static func versions() {
        check(UpdateManager.isVersion("1.10.0", newerThan: "1.9.2"), "1.10.0 is newer than 1.9.2")
        check(UpdateManager.isVersion("1.0.1", newerThan: "1.0"), "1.0.1 is newer than 1.0")
        check(!UpdateManager.isVersion("1.0", newerThan: "1.0.0"), "1.0 equals 1.0.0")
        check(!UpdateManager.isVersion("1.0.0", newerThan: "1.0.1"), "never offers an older version")
    }

    private static func releases() {
        func image(_ url: String, _ name: String = "FOXNOTCH-2.0.0.dmg") -> URL? {
            let json = """
            {"tag_name":"v2.0.0","html_url":"https://github.com/o/r","name":null,
             "assets":[{"name":"notes.txt","browser_download_url":"https://github.com/o/r/notes.txt"},
                       {"name":"\(name)","browser_download_url":"\(url)"}]}
            """
            return (try? JSONDecoder().decode(UpdateManager.Release.self, from: Data(json.utf8)))?.diskImage
        }
        check(image("https://github.com/o/r/a.dmg") != nil, "finds the disk image")
        check(image("http://github.com/o/r/a.dmg") == nil, "refuses plain HTTP")
        check(image("https://example.com/a.dmg") == nil, "refuses another host")
        check(image("https://github.com/o/r/a.zip", "a.zip") == nil, "a release without a disk image")
    }

    private static func installs() throws {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appending(path: "foxnotch-update-test-\(UUID().uuidString)")
        defer { try? files.removeItem(at: scratch) }
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)

        let build = Bundle.main.bundleURL
        let version = UpdateManager.shared.currentVersion
        guard let own = UpdateInstaller.designatedRequirement(of: build),
              let other = UpdateInstaller.designatedRequirement(of: URL(fileURLWithPath: "/System/Applications/Calculator.app")) else {
            failed.append("reads code requirements")
            return
        }
        check(!UpdateInstaller.isAdHocSigned(URL(fileURLWithPath: "/System/Applications/Calculator.app")), "a certificate isn't ad-hoc")
        check(UpdateInstaller.requirementForSelfUpdate() == nil, "a development build never replaces itself")

        let installed = scratch.appending(path: "Installed.app", directoryHint: .isDirectory)
        try files.createDirectory(at: installed, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: installed.appending(path: "old"))

        func image(_ name: String, tampered: Bool) throws -> URL {
            let source = scratch.appending(path: name, directoryHint: .isDirectory)
            try files.createDirectory(at: source, withIntermediateDirectories: true)
            let app = source.appending(path: "FOXNOTCH.app", directoryHint: .isDirectory)
            try files.copyItem(at: build, to: app)
            if tampered { try Data("x".utf8).write(to: app.appending(path: "Contents/Resources/extra")) }
            let dmg = scratch.appending(path: "\(name).dmg")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = ["create", "-quiet", "-volname", name, "-srcfolder", source.path, "-format", "UDZO", dmg.path]
            try process.run()
            process.waitUntilExit()
            return dmg
        }
        func error(_ dmg: URL, _ version: String, _ requirement: SecRequirement) -> UpdateInstaller.InstallError? {
            do {
                _ = try UpdateInstaller.stage(diskImage: dmg, version: version, replacing: installed, requirement: requirement)
                return nil
            } catch { return error as? UpdateInstaller.InstallError }
        }

        let good = try image("good", tampered: false)
        check(error(good, version, other) == .signature, "refuses another developer's signature")
        check(error(good, "999.0", own) == .wrongVersion, "refuses an unexpected version")
        check(error(try image("tampered", tampered: true), version, own) == .signature, "refuses a changed app")
        check(error(scratch.appending(path: "missing.dmg"), version, own) == .diskImage, "refuses a broken disk image")
        check(files.fileExists(atPath: installed.appending(path: "old").path), "a refused update leaves the app alone")

        let update = try UpdateInstaller.stage(diskImage: good, version: version, replacing: installed, requirement: own)
        try UpdateInstaller.install(update, replacing: installed)
        check(UpdateInstaller.isValid(installed, requirement: own), "the installed update is intact")
        check(!files.fileExists(atPath: installed.appending(path: "old").path), "the old app is gone")
        check(!files.fileExists(atPath: update.folder.path), "nothing is left behind")
    }
}
#endif
