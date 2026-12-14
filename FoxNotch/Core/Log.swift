import OSLog

/// Unified logging. View logs in Console.app with subsystem `com.foxnotch.app`.
enum Log {
    static let subsystem = AppIdentity.bundleID

    static let app = Logger(subsystem: subsystem, category: "app")
    static let island = Logger(subsystem: subsystem, category: "island")
    static let music = Logger(subsystem: subsystem, category: "music")
    static let calendar = Logger(subsystem: subsystem, category: "calendar")
    static let hotkeys = Logger(subsystem: subsystem, category: "hotkeys")
    static let updates = Logger(subsystem: subsystem, category: "updates")
}
