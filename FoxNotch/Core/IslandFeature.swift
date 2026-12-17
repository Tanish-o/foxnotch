import SwiftUI

/// Stable identifier for a feature module. Used for settings keys and
/// shortcuts, so never change an existing raw value.
struct FeatureID: Hashable, Codable, RawRepresentable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
}

/// A FOXNOTCH feature module.
///
/// The island core knows nothing about Music or Calendar. Each
/// feature conforms to this protocol, is registered once in `AppDelegate`, and
/// talks to the island only through `IslandHost`. To add a feature, create a
/// folder under `Features/`, conform to `IslandFeature`, and register it.
@MainActor
protocol IslandFeature: AnyObject {
    var id: FeatureID { get }
    /// Name shown in Settings and tooltips.
    var title: String { get }
    /// SF Symbol shown in the island's feature tabs.
    var symbolName: String { get }
    /// One-line explanation shown in Settings › Features.
    var summary: String { get }
    /// Height of this feature's expanded content, below the notch row.
    var expandedContentHeight: CGFloat { get }
    /// Small count shown on the feature's tab (e.g. unread items).
    var badgeCount: Int { get }
    /// Width the feature's expanded content needs, if wider than the
    /// standard island. Nil uses the standard width.
    var expandedContentWidth: CGFloat? { get }
    /// Gives the feature its own button in the expanded island's header
    /// (next to Apps), which opens it and, clicked again, goes back.
    var showsHeaderButton: Bool { get }
    /// The idle home screen: shown when the island opens while no activity
    /// is going on, and returned to when the last activity ends.
    var isHome: Bool { get }
    /// Glow strength (0...1) while this feature is expanded; nil is full.
    var expandedGlow: Double? { get }

    /// Called when the feature is enabled (at launch, or when switched on).
    func activate(host: IslandHost)
    /// Called when the feature is disabled or FOXNOTCH is turned off.
    /// Must stop all observers, timers and live activities.
    func deactivate()

    /// The feature's full view, shown when the island is expanded on it.
    func makeExpandedView() -> AnyView
    /// Called when the user opens this feature's tab.
    func didBecomeVisible()
}

extension IslandFeature {
    var badgeCount: Int { 0 }
    var expandedContentWidth: CGFloat? { nil }
    var showsHeaderButton: Bool { false }
    var isHome: Bool { false }
    var expandedGlow: Double? { nil }
    func didBecomeVisible() {}
}

/// What features can ask of the island.
@MainActor
protocol IslandHost: AnyObject {
    /// Shows (or replaces) this feature's compact live activity, which sits
    /// on either side of the notch while the island is collapsed. Pass `nil`
    /// to remove it.
    func setLiveActivity(_ activity: LiveActivity?, for feature: FeatureID)
    /// Queues a temporary alert (e.g. an incoming event).
    func enqueueAlert(_ alert: IslandAlert)
    /// Expands the island on the given feature.
    func open(feature: FeatureID)
}

/// Compact content shown around the notch while the island is collapsed,
/// like the iPhone's Dynamic Island live activities.
struct LiveActivity {
    var priority: Int
    var leadingWidth: CGFloat
    var trailingWidth: CGFloat
    var leading: AnyView
    var trailing: AnyView

    /// Ambient content chosen by the user (home screen widgets around the
    /// notch), not something going on: it never appears in the activity
    /// selector and any real activity replaces it.
    var isAmbient = false

    /// Which "Around the notch" switch in Settings › Notifications hides
    /// it. Nil: always shown (e.g. Home's items, chosen by the user).
    var indicator: IslandIndicator? = nil

    // MARK: Smart Activity Stack metadata (optional; defaults keep existing features working)

    /// Priority tier category. When nil, `IslandController` infers it from `FeatureID` / `indicator`.
    var category: ActivityCategory? = nil
    /// Lifecycle state (`.active`, `.paused`, `.completed`, `.alert`).
    var state: ActivityState = .active
    /// Concise real status line shown in the Smart Activity Stack overview card.
    var subtitle: String? = nil
    /// Whether the user can dismiss this activity from the stack without disabling the feature.
    var isDismissible: Bool = true
    /// Optional expiration time (e.g. for completed activities). Nil means persistent until cleared.
    var expiresAt: Date? = nil

    /// Width of each wing. The island is centred on the notch, so both
    /// sides are always laid out at the wider of the two widths.
    var wingWidth: CGFloat { max(leadingWidth, trailingWidth) }
}

/// A temporary, queued banner shown below the notch.
struct IslandAlert: Identifiable {
    var id = UUID()
    /// The feature the alert belongs to, if any (opening the island from an
    /// alert selects it). System events belong to no feature.
    var featureID: FeatureID?
    /// Seconds the alert stays after it was shown or last updated.
    var duration: TimeInterval
    var contentHeight: CGFloat
    var content: AnyView
    /// Higher shows first and can interrupt a lower one.
    var priority: Int = 0
    /// Alerts with the same key are one alert: a new one replaces the queued
    /// or showing one in place (e.g. holding a volume key down updates one
    /// indicator instead of queueing many).
    var key: String?
    /// Momentary information (volume, brightness). Dropped rather than
    /// queued while the island is open or when something more important
    /// interrupts it.
    var isTransient = false
    /// Only refreshes this alert if it is the one showing (same key); never
    /// shows or queues on its own. For late follow-up values, so a delayed
    /// reading can't bring back an alert something newer replaced.
    var updatesOnly = false
    /// Which Settings › Notifications switch controls it. Nil: not
    /// user-switchable (debug snapshots).
    var notice: IslandNotice? = nil
    /// Shown even when its kind is switched off or "Only critical alerts"
    /// is on (critically low battery, a failed AI task).
    var isCritical = false
    /// The banner's text, to recognise a duplicate or an unchanged state
    /// (same key and signature as last time). Nil skips that check.
    var signature: String? = nil
}
