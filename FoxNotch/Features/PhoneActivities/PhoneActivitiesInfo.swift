import Foundation

/// iPhone Live Activities on the Mac: what FOXNOTCH can and can't do.
///
/// Investigated 2026-12-13. Since macOS 26 (Tahoe), Live Activities from a
/// nearby iPhone appear in the Mac's menu bar via iPhone Mirroring /
/// Continuity. macOS offers third-party apps no public API to:
/// - read those mirrored Live Activities (ActivityKit is iOS-only; there is
///   no macOS framework, entitlement or notification that exposes them),
/// - move or hide the system's menu-bar presentation, or
/// - receive another app's Live Activity push updates.
/// The only ways in would be private frameworks, reading other processes'
/// windows through Accessibility, or screen capture, all of which FOXNOTCH's
/// rules exclude. So this module deliberately has no runtime code: it
/// documents the limitation (shown in Settings) and lists the supported
/// alternatives. It is kept separate from Live Sports, which uses its own
/// authorised data source and is not a mirror of anything on the iPhone.
enum PhoneActivitiesInfo {
    static let title = "iPhone Live Activities"

    static let limitation = """
        macOS shows Live Activities from your iPhone in the menu bar, but it gives other apps no public way to read them or to move them into the island. FOXNOTCH only uses public APIs, so it can't show them and doesn't try.
        """

    static let alternatives: [String] = [
        "Live Sports follows football and cricket scores directly from a sports data API, with highlights in the island.",
        "Transfers shows downloads in progress on this Mac.",
        "Calendar shows your next events from Apple Calendar on this Mac.",
    ]
}
