import AppKit

/// Detects that the previous session ended unexpectedly and offers to show
/// the crash report. Nothing is ever uploaded: the user decides whether to
/// share the report (for example in a GitHub issue).
@MainActor
enum CrashMonitor {
    private static var markerURL: URL {
        AppIdentity.supportDirectory.appendingPathComponent("session.running")
    }

    /// Call at launch. Returns true if the last session did not quit cleanly.
    @discardableResult
    static func sessionStarted() -> Bool {
        let url = markerURL
        let crashed = FileManager.default.fileExists(atPath: url.path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data().write(to: url)
        #if DEBUG
        // Stopping a debug session from Xcode kills the app without a clean
        // quit, which would look like a crash every time.
        return false
        #else
        return crashed
        #endif
    }

    /// Call on clean quit.
    static func sessionEnded() {
        try? FileManager.default.removeItem(at: markerURL)
    }

    static func offerReport() {
        let alert = NSAlert()
        alert.messageText = "FOXNOTCH quit unexpectedly"
        alert.informativeText = "FOXNOTCH has restarted. If this keeps happening, you can share the crash report in a GitHub issue. Nothing is sent automatically."
        alert.addButton(withTitle: "Show Crash Report")
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            revealLatestReport()
        }
    }

    private static func revealLatestReport() {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let reports = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]))?
            .filter { $0.lastPathComponent.hasPrefix(AppIdentity.executableName + "-") || $0.lastPathComponent.hasPrefix(AppIdentity.executableName + "_") }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        if let latest = reports?.first {
            NSWorkspace.shared.activateFileViewerSelecting([latest])
        } else {
            NSWorkspace.shared.open(folder)
        }
    }
}
