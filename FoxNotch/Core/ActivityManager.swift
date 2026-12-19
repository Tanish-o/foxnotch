import SwiftUI

/// Who wins the island when several things want it.
///
/// Live activities (around the notch while collapsed) and alerts (the brief
/// expansion below the notch) share one priority scale per kind. Music is the
/// primary live activity, so the newer modules stay below it: a transfer or a
/// match score never takes the collapsed island from music. Their important
/// moments (a goal, a finished download) arrive as short alerts instead,
/// after which the island returns to whatever it showed before (music, a
/// score, idle). At equal priority the most recent one wins.
enum ActivityPriority {
    // Live activities (collapsed island).
    static let music = 100
    static let transfer = 70
    static let sportsScore = 60
    /// An AI agent working on a task.
    static let aiTask = 65
    /// The selected AI agent's usage: below everything else, so it only
    /// shows when nothing more current is around the notch.
    static let aiUsage = 40
    /// A running focus session, break or timer: the user started it and
    /// the time left is the point, so it sits just above music (a paused
    /// one drops below it).
    static let focus = 105

    // Alerts (temporary expansion). System events use 40...100
    // (`SystemEventPriority`); low and critical battery stay on top.
    static let sportsHighlight = 70
    static let aiUsageWarning = 65
    static let aiTaskFinished = 55
    static let focusFinished = 68
    static let transferFinished = 50
}

/// How a highlight is tinted.
enum ActivityTone: Equatable {
    case normal, positive, warning, critical

    var color: Color {
        switch self {
        case .normal: Theme.purpleLight
        case .positive: Theme.positive
        case .warning: Theme.warning
        case .critical: Theme.critical
        }
    }
}

/// A short moment worth expanding the island for: a goal, a wicket, a
/// finished download, an API limit reached.
struct ActivityHighlight: Equatable {
    var feature: FeatureID
    /// Highlights with the same key replace each other (one per match, one
    /// per transfer) instead of queueing.
    var key: String
    var priority: Int
    var symbol: String
    var title: String
    var subtitle: String?
    var trailing: String?
    var tone: ActivityTone = .normal
    var duration: TimeInterval = 4
    /// The Settings › Notifications switch that controls it.
    var notice: IslandNotice
    /// Shown even when its switch is off (a failed AI task).
    var isCritical = false
}

/// Coordinates the activity modules (AI usage, live sports, file transfers)
/// with the island and with music, calendar and system events.
///
/// The island core (`IslandController`) already arbitrates: expanded >
/// alert > live activity > idle; a more important alert interrupts a less
/// important one; the interrupted alert comes back unless it was momentary;
/// when an alert ends the island restores the live activity underneath.
/// This class adds the policy for the new modules on top: their priorities
/// (`ActivityPriority`), a consistent highlight look, and per-key coalescing.
@MainActor
final class ActivityManager {
    private weak var host: IslandHost?

    func attach(host: IslandHost) {
        self.host = host
    }

    /// Shows or replaces a module's compact live activity. Its views should
    /// observe the module's model, so this is called only when the activity
    /// appears, changes state, or disappears.
    func setLive(_ activity: LiveActivity?, for feature: FeatureID) {
        host?.setLiveActivity(activity, for: feature)
    }

    /// Shows or updates a live activity with explicit Smart Activity Stack metadata.
    func setLive(
        _ activity: LiveActivity?,
        for feature: FeatureID,
        category: ActivityCategory?,
        state: ActivityState = .active,
        subtitle: String? = nil,
        isDismissible: Bool = true,
        expiresAt: Date? = nil
    ) {
        guard var activity else {
            host?.setLiveActivity(nil, for: feature)
            return
        }
        activity.category = category ?? activity.category
        activity.state = state
        activity.subtitle = subtitle ?? activity.subtitle
        activity.isDismissible = isDismissible
        activity.expiresAt = expiresAt ?? activity.expiresAt
        host?.setLiveActivity(activity, for: feature)
    }

    /// Briefly expands the island with a highlight.
    func flash(_ highlight: ActivityHighlight) {
        host?.enqueueAlert(IslandAlert(
            featureID: highlight.feature,
            duration: highlight.duration,
            contentHeight: ActivityHighlightView.contentHeight,
            content: AnyView(ActivityHighlightView(highlight: highlight)),
            priority: highlight.priority,
            key: "activity.\(highlight.key)",
            notice: highlight.notice,
            isCritical: highlight.isCritical,
            signature: [highlight.title, highlight.subtitle ?? "", highlight.trailing ?? ""].joined(separator: "|")
        ))
    }
}

/// The look of an activity highlight, matching the system-event alerts: an
/// icon in a soft tinted circle, a title and a status line.
struct ActivityHighlightView: View {
    static let contentHeight: CGFloat = 42

    let highlight: ActivityHighlight
    @State private var appeared = false

    var body: some View {
        let tint = highlight.tone.color
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.18))
                Circle().stroke(tint.opacity(0.35), lineWidth: 0.5)
                Image(systemName: highlight.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, options: .nonRepeating, value: appeared)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(highlight.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let trailing = highlight.trailing {
                        Text(trailing)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(tint)
                            .lineLimit(1)
                    }
                }
                if let subtitle = highlight.subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onAppear { appeared = true }
        .accessibilityElement(children: .combine)
    }
}
