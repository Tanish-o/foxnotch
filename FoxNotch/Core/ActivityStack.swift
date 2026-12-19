import SwiftUI

/// Categories of live activities in FOXNOTCH's Smart Activity Stack, ordered
/// from highest to lowest default priority.
///
/// Stored by raw value in `AppSettings`, so never rename existing cases.
enum ActivityCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case critical
    case timeSensitive
    case interactive
    case media
    case calendar
    case background
    case passive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .critical: "Critical system events"
        case .timeSensitive: "Time-sensitive alerts"
        case .interactive: "Interactive active tasks"
        case .media: "Music & media playback"
        case .calendar: "Upcoming calendar events"
        case .background: "Background progress"
        case .passive: "Passive system monitoring"
        }
    }

    var shortTitle: String {
        switch self {
        case .critical: "Critical"
        case .timeSensitive: "Time-sensitive"
        case .interactive: "Active tasks"
        case .media: "Media"
        case .calendar: "Calendar"
        case .background: "Background"
        case .passive: "Monitoring"
        }
    }

    var symbolName: String {
        switch self {
        case .critical: "exclamationmark.triangle.fill"
        case .timeSensitive: "bolt.circle.fill"
        case .interactive: "sparkles"
        case .media: "music.note"
        case .calendar: "calendar"
        case .background: "arrow.down.circle.fill"
        case .passive: "gauge.with.dots.needle.67percent"
        }
    }

    /// Base priority when the user hasn't customized category ordering.
    /// Higher values take presentation priority when auto-switching is on.
    var defaultPriority: Int {
        switch self {
        case .critical: 1000
        case .timeSensitive: 120
        case .interactive: 110
        case .media: 100
        case .calendar: 85
        case .background: 70
        case .passive: 40
        }
    }

    /// Whether this category can bypass the anti-flicker cooldown.
    var bypassesCooldown: Bool {
        self == .critical || self == .timeSensitive
    }

    /// Whether FOXNOTCH currently has a live integration feeding this tier
    /// (others stay ready in the model for future features without faking data).
    var isCurrentlyIntegrated: Bool {
        switch self {
        case .critical, .timeSensitive, .interactive, .media, .calendar, .background, .passive: true
        }
    }

    /// Best-effort default category inferred from a feature's `FeatureID`
    /// when a feature doesn't specify one explicitly.
    static func inferred(for featureID: FeatureID, indicator: IslandIndicator?) -> ActivityCategory {
        if let indicator {
            switch indicator {
            case .music: return .media
            case .aiTasks: return .interactive
            case .downloads: return .background
            case .sports: return .timeSensitive
            case .focus: return .interactive
            }
        }
        switch featureID.rawValue {
        case "music": return .media
        case "calendar": return .calendar
        case "aiUsage": return .interactive
        case "transfers": return .background
        case "liveSports": return .timeSensitive
        case "systemStats": return .passive
        case "focus": return .interactive
        default: return .background
        }
    }
}

/// Lifecycle state of an activity in the Smart Activity Stack.
enum ActivityState: String, Equatable, Codable, Sendable {
    case active
    case paused
    case completed
    case alert

    var title: String {
        switch self {
        case .active: "Active"
        case .paused: "Paused"
        case .completed: "Done"
        case .alert: "Alert"
        }
    }

    var tint: Color {
        switch self {
        case .active: Theme.purpleLight
        case .paused: Theme.warning
        case .completed: Theme.positive
        case .alert: Theme.critical
        }
    }

    /// Adjustment applied on top of category priority so active/alert items
    /// surface ahead of paused/completed items in the same tier.
    var priorityOffset: Int {
        switch self {
        case .alert: 25
        case .active: 0
        case .paused: -15
        case .completed: -25
        }
    }

    var isUrgent: Bool { self == .alert }
}

/// Snapshot entry representing one real activity in the Smart Activity Stack.
struct StackedActivity: Identifiable, Equatable, Sendable {
    var id: FeatureID
    var category: ActivityCategory
    var state: ActivityState
    var title: String
    var subtitle: String?
    var symbolName: String
    var basePriority: Int
    var effectivePriority: Int
    var isAmbient: Bool
    var isDismissible: Bool
    var isPinned: Bool
    var indicator: IslandIndicator?
    var updatedAt: Date
    var expiresAt: Date?

    var statusColor: Color { state.tint }
}

/// Pure priority & anti-flicker helper for the Smart Activity Stack.
enum ActivityStackPolicy {
    /// Computes an activity's effective priority using user category overrides
    /// (when present) and its live state.
    static func effectivePriority(
        basePriority: Int,
        category: ActivityCategory,
        state: ActivityState,
        categoryOverrides: [String: Int]
    ) -> Int {
        let tierBase = categoryOverrides[category.rawValue] ?? category.defaultPriority
        // Preserve any feature-specific priority offset relative to the category default.
        let featureDelta = basePriority - category.defaultPriority
        return tierBase + featureDelta + state.priorityOffset
    }

    /// Returns whether `candidate` may immediately displace `current` under
    /// anti-flicker rules.
    static func canAutoSwitch(
        from current: StackedActivity,
        to candidate: StackedActivity,
        autoSwitchEnabled: Bool,
        cooldown: TimeInterval,
        lastSwitchDate: Date?,
        now: Date
    ) -> Bool {
        if candidate.id == current.id { return false }
        // Critical / alert items always break through immediately.
        if candidate.state.isUrgent || candidate.category == .critical {
            return true
        }
        guard autoSwitchEnabled else { return false }
        // Never steal focus from a pinned (user-selected) item unless urgent.
        if current.isPinned { return false }
        guard candidate.effectivePriority > current.effectivePriority else { return false }
        if let lastSwitchDate, cooldown > 0, now.timeIntervalSince(lastSwitchDate) < cooldown {
            return false
        }
        return true
    }
}
