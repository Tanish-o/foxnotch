import Foundation

/// What the island's glow says about what the Mac is doing (the Smart
/// Reactive Island, DECISIONS A50). Derived only from real state the island
/// already has: its mode, the alert showing and the live activity on top.
/// Nothing here samples or polls; it changes when that state changes.
enum IslandMood: Equatable {
    /// Nothing going on: dim and unobtrusive.
    case idle
    /// Music playing (glow follows the play state: macOS offers no public
    /// API for other apps' audio levels, so it breathes, it doesn't "hear").
    case music
    /// An AI agent is working on a task.
    case working
    /// A task, session or timer just finished well.
    case success
    /// Charger connected or disconnected, charging paused or done.
    case energy
    /// A low battery warning.
    case lowBattery
    /// A Focus session or break is running: calmer.
    case focus
    /// Volume or brightness keys.
    case adjusting
    /// Anything else (opened island, other alerts and activities).
    case neutral

    /// The mood for the island's current state.
    static func resolve(mode: IslandMode, alert: IslandAlert?, live: LiveActivity?) -> IslandMood {
        switch mode {
        case .idle:
            return .idle
        case .expanded:
            return .neutral
        case .alert:
            guard let alert else { return .neutral }
            switch alert.notice {
            case .battery?: return .lowBattery
            case .power?: return .energy
            case .volume?, .brightness?: return .adjusting
            case .aiTasks?: return alert.isCritical ? .lowBattery : .success
            case .focus?: return .success
            default: return .neutral
            }
        case .live:
            guard let live, !live.isAmbient else { return .idle }
            switch (live.indicator, live.state) {
            case (.music?, .active): return .music
            case (.aiTasks?, .active): return .working
            case (_, .completed): return .success
            case (.focus?, _): return .focus
            case (_, .paused): return .idle
            default: return .neutral
            }
        }
    }
}
