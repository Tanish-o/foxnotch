import AppKit
import Darwin

/// Finds AI agents installed on this Mac by looking in the places they are
/// normally installed: app folders (through Launch Services) and the usual
/// command-line install directories (Homebrew, npm, bun, pipx, ...).
///
/// It never scans the disk: it only checks whether specific files exist.
/// Results are cached by `AIUsageService` and refreshed at launch and when
/// the AI Usage section opens (if older than 10 minutes).
enum AIAgentDiscoveryService {
    /// Directories command-line agents are installed into. GUI apps don't
    /// inherit the shell's PATH, so the common ones are listed explicitly.
    static var commandLineDirectories: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var paths = [
            home.appending(path: ".local/bin"),
            home.appending(path: "bin"),
            URL(filePath: "/opt/homebrew/bin"),
            URL(filePath: "/usr/local/bin"),
            home.appending(path: ".npm-global/bin"),
            home.appending(path: ".bun/bin"),
            home.appending(path: ".volta/bin"),
            home.appending(path: ".cargo/bin"),
            home.appending(path: ".deno/bin"),
            home.appending(path: ".claude/local"),
            home.appending(path: "Library/pnpm"),
        ]
        // nvm: one bin directory per installed Node version.
        let nvm = home.appending(path: ".nvm/versions/node")
        if let versions = try? FileManager.default.contentsOfDirectory(at: nvm, includingPropertiesForKeys: nil) {
            paths += versions.map { $0.appending(path: "bin") }
        }
        return paths
    }

    /// The first executable with one of these names in the usual directories
    /// or at one of the extra full paths.
    static func findExecutable(named names: [String], extraPaths: [String] = []) -> AIAgentInstallation? {
        let fileManager = FileManager.default
        let candidates = commandLineDirectories.flatMap { directory in names.map { directory.appending(path: $0) } }
            + extraPaths.map { URL(filePath: $0) }
        for url in candidates where fileManager.isExecutableFile(atPath: url.path) {
            return AIAgentInstallation(location: url, resolved: url.resolvingSymlinksInPath())
        }
        return nil
    }

    /// The installed app with one of these bundle identifiers, if any.
    static func findApp(bundleIDs: [String]) -> AIAgentInstallation? {
        for bundleID in bundleIDs {
            let urls = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
            if let url = urls.first(where: { !$0.path.contains("/.Trash/") }) {
                return AIAgentInstallation(location: url, resolved: url.resolvingSymlinksInPath(), bundleID: bundleID)
            }
        }
        return nil
    }

    static func appName(at url: URL) -> String? {
        let bundle = Bundle(url: url)
        return bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
    }
}

/// A snapshot of which programs are running, to answer "is this agent
/// running now?". Only executable paths are read (public libproc calls),
/// never arguments or anything else about a process. Processes FOXNOTCH
/// started itself (e.g. its own usage query) are left out.
struct RunningProcesses: Sendable {
    private let executables: Set<String>
    private let appBundleIDs: Set<String>

    static func capture() -> RunningProcesses {
        let ownPID = getpid()
        var paths = Set<String>()
        let count = proc_listallpids(nil, 0)
        if count > 0 {
            var pids = [pid_t](repeating: 0, count: Int(count) + 32)
            let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            for pid in pids.prefix(Int(max(0, filled))) where pid > 0 && pid != ownPID {
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout<proc_bsdinfo>.size)
                if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, pid_t(info.pbi_ppid) == ownPID {
                    continue
                }
                let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
                if length > 0 { paths.insert(String(cString: buffer)) }
            }
        }
        let apps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return RunningProcesses(executables: paths, appBundleIDs: apps)
    }

    func contains(executable: URL) -> Bool {
        executables.contains(executable.path)
    }

    /// Any running program inside this directory (e.g. a versioned install
    /// directory, so an update in progress still counts).
    func containsAny(inDirectory directory: URL) -> Bool {
        let prefix = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        return executables.contains { $0.hasPrefix(prefix) }
    }

    func isAppRunning(_ bundleID: String) -> Bool {
        appBundleIDs.contains(bundleID)
    }
}
