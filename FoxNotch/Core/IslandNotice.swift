import Foundation

/// The kinds of banners FOXNOTCH can show in the island, each with its own
/// on/off switch in Settings › Notifications. Only things FOXNOTCH really
/// shows are listed here. These are FOXNOTCH's own island banners, not macOS
/// notifications (FOXNOTCH doesn't read or mirror those; DECISIONS D8).
///
/// Turning a kind off hides its banner only: whatever produces it keeps
/// running (monitoring, the fox's reactions, Home widgets, the feature's
/// own view). Stored by raw value, so never change an existing one.
enum IslandNotice: String, CaseIterable, Identifiable, Codable, Sendable {
    case phones, bluetooth, wifi
    case power, battery
    case volume, brightness
    case aiTasks, aiLimits, downloads, sports, focus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .phones: "iPhone, iPad and Mac connections"
        case .bluetooth: "Bluetooth accessories"
        case .wifi: "Wi-Fi"
        case .power: "Charger and charging"
        case .battery: "Low battery"
        case .volume: "Volume"
        case .brightness: "Display brightness"
        case .aiTasks: "AI agent tasks"
        case .aiLimits: "AI usage limits"
        case .downloads: "Finished downloads"
        case .sports: "Live sports highlights"
        case .focus: "Focus sessions and timers"
        }
    }

    /// One plain sentence under the switch.
    var detail: String {
        switch self {
        case .phones: "Your iPhone, iPad or another Mac connecting over Bluetooth (Continuity and Personal Hotspot do this often)."
        case .bluetooth: "Headphones, keyboards, mice, speakers and other accessories connecting."
        case .wifi: "Connected, disconnected, reconnected and Wi-Fi turned off."
        case .power: "Power adapter connected or disconnected, charging paused, fully charged."
        case .battery: "A warning at 20%. Warnings at 10% and 5% are critical and always show."
        case .volume: "The volume level when you press the volume keys."
        case .brightness: "The brightness level when you press the brightness keys."
        case .aiTasks: "An agent finished or stopped a task. Failed tasks are critical and always show."
        case .aiLimits: "An AI provider's stated limit is almost or fully used."
        case .downloads: "A download in your watched folder finished or stopped."
        case .sports: "Goals, wickets, breaks and results for matches you follow."
        case .focus: "A focus session, break or timer ended."
        }
    }

    var symbolName: String {
        switch self {
        case .phones: "iphone"
        case .bluetooth: "headphones"
        case .wifi: "wifi"
        case .power: "powerplug.fill"
        case .battery: "battery.25percent"
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .aiTasks: "sparkles"
        case .aiLimits: "gauge.with.dots.needle.67percent"
        case .downloads: "arrow.down.circle.fill"
        case .sports: "sportscourt.fill"
        case .focus: "timer"
        }
    }

    /// Direct feedback for a key the user just pressed, not news: still
    /// shown with "Only critical alerts" on (otherwise the volume keys
    /// would give no feedback at all while FOXNOTCH handles them).
    var isFeedback: Bool { self == .volume || self == .brightness }

    /// Whether some alerts of this kind are critical and show even when the
    /// kind is switched off.
    var hasCriticalAlerts: Bool { self == .battery || self == .aiTasks }
}

/// Indicators shown around the notch while the island is collapsed (live
/// activities). Turning one off hides it there only; the feature keeps
/// running and its view in the open island is unchanged.
enum IslandIndicator: String, CaseIterable, Identifiable, Codable, Sendable {
    case music, downloads, aiTasks, sports, focus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: "Now Playing"
        case .downloads: "Downloads in progress"
        case .aiTasks: "AI agent working"
        case .sports: "Live score"
        case .focus: "Focus timer"
        }
    }

    var detail: String {
        switch self {
        case .music: "Artwork and the playback indicator while Music or Spotify plays."
        case .downloads: "Progress of a download in your watched folder."
        case .aiTasks: "A small working indicator while an AI agent runs a task, and its result when it ends."
        case .sports: "The score of a followed match while it's in play."
        case .focus: "The time left in a focus session, break or timer."
        }
    }

    var symbolName: String {
        switch self {
        case .music: "music.note"
        case .downloads: "arrow.down.circle"
        case .aiTasks: "sparkles"
        case .sports: "sportscourt"
        case .focus: "timer"
        }
    }
}

/// Decides whether a banner reaches the island: the user's switches,
/// "Only critical alerts", and duplicate suppression. Every alert passes
/// through here (`IslandController.enqueueAlert`), whichever feature sent it.
@MainActor
final class IslandNoticeFilter {
    /// The exact same banner for the same thing within this time is a
    /// duplicate (critical alerts too).
    static let duplicateWindow: TimeInterval = 8
    /// The same banner again for the same thing, with nothing different
    /// shown for it in between, means its state hasn't changed: not shown
    /// again for this long (non-critical alerts).
    static let unchangedStateWindow: TimeInterval = 30 * 60

    private var lastShown: [String: (signature: String, date: Date)] = [:]

    func admit(_ alert: IslandAlert, settings: AppSettings, now: Date = Date()) -> Bool {
        if let notice = alert.notice, !alert.isCritical {
            guard settings.isNoticeEnabled(notice) else { return false }
            if settings.onlyCriticalNotices, !notice.isFeedback { return false }
        }
        // Momentary values and in-place refreshes are updates, not repeats.
        guard !alert.isTransient, !alert.updatesOnly, let key = alert.key, let signature = alert.signature else {
            return true
        }
        let window = alert.isCritical ? Self.duplicateWindow : Self.unchangedStateWindow
        if let last = lastShown[key], last.signature == signature, now.timeIntervalSince(last.date) < window {
            return false
        }
        lastShown[key] = (signature, now)
        if lastShown.count > 200 {
            // Old entries can't suppress anything any more.
            lastShown = lastShown.filter { now.timeIntervalSince($0.value.date) < Self.unchangedStateWindow }
        }
        return true
    }
}
