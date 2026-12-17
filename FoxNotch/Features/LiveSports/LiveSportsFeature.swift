import SwiftUI

extension FeatureID {
    static let liveSports = FeatureID("liveSports")
}

/// Live sports: followed matches' scores around the notch while in play,
/// details when expanded, and brief highlights for goals, wickets, breaks
/// and results. Uses authorised sports APIs with the user's own keys.
@MainActor
final class LiveSportsFeature: IslandFeature {
    let id = FeatureID.liveSports
    let title = "Live Sports"
    let symbolName = "sportscourt"
    let summary = "Follow football and cricket matches: live score around the notch, highlights for goals, wickets and results. Needs your own sports API key."
    let expandedContentHeight: CGFloat = 150

    let service = LiveSportsService()
    private let settings: AppSettings
    private let activities: ActivityManager
    private var isActive = false
    private var liveShown = false

    var badgeCount: Int { 0 }

    init(settings: AppSettings, activities: ActivityManager) {
        self.settings = settings
        self.activities = activities
        service.refreshInterval = { [settings] in settings.sportsRefreshInterval }
        // The compact score appears and disappears with the match's state;
        // its views observe the service for the values themselves.
        observeChanges({ [service] in service.compactMatch?.id }) { [weak self] _ in
            self?.updateLiveActivity()
        }
    }

    func activate(host: IslandHost) {
        isActive = true
        service.onUpdate = { [weak self] old, new in self?.matchChanged(from: old, to: new) }
        service.start()
        updateLiveActivity()
    }

    func deactivate() {
        isActive = false
        service.stop()
        liveShown = false
        activities.setLive(nil, for: id)
    }

    func didBecomeVisible() {
        if service.followed.isEmpty, service.browseState == .idle {
            service.loadBrowse()
        }
    }

    func makeExpandedView() -> AnyView {
        AnyView(LiveSportsExpandedView(service: service))
    }

    private func updateLiveActivity() {
        guard isActive else { return }
        let shouldShow = service.compactMatch != nil
        guard shouldShow != liveShown else { return }
        liveShown = shouldShow
        activities.setLive(shouldShow ? LiveActivity(
            priority: ActivityPriority.sportsScore,
            leadingWidth: 72,
            trailingWidth: 72,
            leading: AnyView(SportsCompactLeading(service: service)),
            trailing: AnyView(SportsCompactTrailing(service: service)),
            indicator: .sports
        ) : nil, for: id)
    }

    // MARK: Highlights

    private func matchChanged(from old: SportsMatch, to new: SportsMatch) {
        // Settings › Notifications › Live sports highlights decides whether
        // it shows (`sportsHighlights`).
        guard let highlight = Self.highlight(from: old, to: new) else { return }
        activities.flash(highlight)
    }

    /// The most important change between two fresh readings, if any.
    static func highlight(from old: SportsMatch, to new: SportsMatch) -> ActivityHighlight? {
        let scoreLine = "\(new.home.short) \(new.home.score ?? "–") · \(new.away.short) \(new.away.score ?? "–")"
        func make(_ symbol: String, _ title: String, _ subtitle: String?, tone: ActivityTone = .normal, duration: TimeInterval = 5) -> ActivityHighlight {
            ActivityHighlight(
                feature: .liveSports, key: "sports.\(new.id)", priority: ActivityPriority.sportsHighlight,
                symbol: symbol, title: title, subtitle: subtitle, trailing: scoreLine, tone: tone, duration: duration,
                notice: .sports
            )
        }

        if new.phase == .finished, old.phase != .finished {
            let title = new.sport == .football ? "Full time" : "Match ended"
            return make("flag.checkered", title, new.sport == .cricket ? new.status : new.title, tone: .positive, duration: 6)
        }

        switch new.sport {
        case .football:
            let homeScored = (new.homeGoals ?? 0) > (old.homeGoals ?? 0)
            let awayScored = (new.awayGoals ?? 0) > (old.awayGoals ?? 0)
            if homeScored || awayScored {
                let team = homeScored ? new.home.name : new.away.name
                let scorer = new.events.last { [.goal, .penalty, .ownGoal].contains($0.kind) }
                let detail = [scorer?.player, scorer?.time].compactMap { $0 }.joined(separator: " · ")
                return make("soccerball", "Goal! \(team)", detail.isEmpty ? new.title : detail, tone: .positive)
            }
            if new.redCards > old.redCards, let card = new.events.last(where: { $0.kind == .redCard }) {
                let detail = [card.player, card.team, card.time].compactMap { $0 }.joined(separator: " · ")
                return make("rectangle.portrait.fill", "Red card", detail, tone: .critical)
            }
            if new.phase == .interval, old.phase == .live {
                return make("pause.circle.fill", new.status, new.title, duration: 4)
            }
        case .cricket:
            if new.innings.count > old.innings.count, !old.innings.isEmpty {
                return make("arrow.triangle.2.circlepath", "Innings break", new.innings.last.map { "\($0.label) under way" }, duration: 5)
            }
            if new.phase == .interval, old.phase == .live {
                return make("pause.circle.fill", "Break", new.status, duration: 4)
            }
            if new.innings.count == old.innings.count, let now = new.innings.last, let before = old.innings.last,
               now.wickets > before.wickets {
                let lost = now.wickets - before.wickets
                return make("figure.cricket", lost > 1 ? "\(lost) wickets" : "Wicket!", "\(now.label) · \(now.runs)/\(now.wickets) (\(Self.overs(now.overs)) ov)", tone: .warning)
            }
        }
        return nil
    }

    static func overs(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
