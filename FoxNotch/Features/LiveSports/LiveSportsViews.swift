import SwiftUI

// MARK: - Collapsed (around the notch)

/// Football: "ARS 2" | "1 CHE". Cricket: batting side "IND 245/6" | "32.4 ov".
/// A stale score is dimmed with an orange dot and never shows a live clock.
struct SportsCompactLeading: View {
    let service: LiveSportsService

    var body: some View {
        if let match = service.compactMatch {
            let stale = service.isStale(match)
            HStack(spacing: 5) {
                Image(systemName: match.sport.symbolName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(stale ? Theme.tertiaryText : Theme.purpleLight)
                Text(leadingText(match))
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(stale ? Theme.secondaryText : Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: match)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stale ? "Score, not up to date" : "Live score")
        }
    }

    private func leadingText(_ match: SportsMatch) -> String {
        switch match.sport {
        case .football:
            return "\(match.home.short) \(match.home.score ?? "–")"
        case .cricket:
            let batting = SportsDisplay.battingTeam(match)
            return "\(batting.short) \(batting.score ?? "–")"
        }
    }
}

struct SportsCompactTrailing: View {
    let service: LiveSportsService

    var body: some View {
        if let match = service.compactMatch {
            let stale = service.isStale(match)
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                if stale {
                    Circle()
                        .fill(ActivityTone.warning.color)
                        .frame(width: 5, height: 5)
                }
                Text(trailingText(match, stale: stale))
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(stale ? Theme.secondaryText : Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
            }
            .padding(.trailing, 10)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: match)
        }
    }

    private func trailingText(_ match: SportsMatch, stale: Bool) -> String {
        switch match.sport {
        case .football:
            return "\(match.away.score ?? "–") \(match.away.short)"
        case .cricket:
            if match.phase == .interval { return "Break" }
            guard !stale, let overs = match.innings.last?.overs else { return SportsDisplay.otherTeam(match).short }
            return "\(LiveSportsFeature.overs(overs)) ov"
        }
    }
}

enum SportsDisplay {
    /// In cricket, the side whose innings is the latest.
    static func battingTeam(_ match: SportsMatch) -> TeamLine {
        guard let label = match.innings.last?.label else { return match.home }
        return label.localizedCaseInsensitiveContains(match.away.name) ? match.away : match.home
    }

    static func otherTeam(_ match: SportsMatch) -> TeamLine {
        battingTeam(match) == match.home ? match.away : match.home
    }

    static func updated(_ date: Date?, now: Date) -> String {
        guard let date else { return "Not updated yet" }
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "Updated just now" }
        return "Updated \(Int(seconds / 60)) min ago"
    }
}

// MARK: - Expanded

struct LiveSportsExpandedView: View {
    let service: LiveSportsService
    @State private var browsing = false

    var body: some View {
        if service.configuredSports.isEmpty {
            IslandMessageView(
                symbol: "key.fill",
                title: "Add a sports API key",
                message: "Live scores come from API-Football (football) and CricketData.org (cricket) with your own free key. Add it in Settings › Live Activities.",
                actionTitle: "Settings",
                action: { AppCommands.openSettings() }
            )
        } else if browsing || service.followed.isEmpty {
            SportsBrowseView(service: service, canClose: !service.followed.isEmpty) { browsing = false }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(service.followed) { match in
                                MatchChip(match: match,
                                          isSelected: service.selectedMatch?.id == match.id,
                                          isPinned: service.pinnedID == match.id,
                                          isStale: service.isStale(match)) {
                                    service.selectedID = match.id
                                }
                            }
                        }
                    }
                    IslandIconButton(symbol: "plus", size: 11, frame: 22, tint: Theme.secondaryText, help: "Find matches") {
                        browsing = true
                        service.loadBrowse()
                    }
                }
                if let match = service.selectedMatch {
                    MatchDetailView(service: service, match: match)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

private struct MatchChip: View {
    let match: SportsMatch
    let isSelected: Bool
    let isPinned: Bool
    let isStale: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if match.phase.isInPlay {
                    Circle()
                        .fill(isStale ? ActivityTone.warning.color : Color(red: 1, green: 0.3, blue: 0.35))
                        .frame(width: 5, height: 5)
                }
                if isPinned {
                    Image(systemName: "pin.fill").font(.system(size: 8))
                }
                Text("\(match.home.short) \(match.home.score ?? "")–\(match.away.score ?? "") \(match.away.short)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Theme.purpleLight : Theme.secondaryText)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(isSelected ? Theme.purple.opacity(0.28) : Theme.raised))
            .overlay(Capsule().stroke(Theme.purple.opacity(isSelected ? 0.6 : 0), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle())
    }
}

private struct MatchDetailView: View {
    let service: LiveSportsService
    let match: SportsMatch

    var body: some View {
        let stale = service.isStale(match)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                teamColumn(match.home, alignment: .leading)
                VStack(spacing: 2) {
                    Text(centerScore)
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(stale ? Theme.secondaryText : Theme.primaryText)
                        .contentTransition(.numericText())
                    statusBadge(stale: stale)
                }
                .frame(minWidth: 90)
                teamColumn(match.away, alignment: .trailing)
            }
            HStack(spacing: 6) {
                Text(detailLine)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(stale && match.phase.isInPlay ? "Not live · " + SportsDisplay.updated(service.lastUpdated[match.id], now: service.now)
                                                   : SportsDisplay.updated(service.lastUpdated[match.id], now: service.now))
                    .font(.system(size: 9.5))
                    .foregroundStyle(stale ? ActivityTone.warning.color : Theme.tertiaryText)
                IslandIconButton(symbol: service.pinnedID == match.id ? "pin.fill" : "pin", size: 10, frame: 20,
                                 tint: service.pinnedID == match.id ? Theme.purpleLight : Theme.secondaryText,
                                 help: service.pinnedID == match.id ? "Unpin" : "Pin around the notch") {
                    service.togglePin(match.id)
                }
                IslandIconButton(symbol: "xmark", size: 9.5, frame: 20, tint: Theme.secondaryText, help: "Stop following") {
                    service.toggleFollow(match)
                }
            }
            if let error = service.errors[match.sport] {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(ActivityTone.warning.color)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised))
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: match)
    }

    private var centerScore: String {
        switch match.sport {
        case .football: "\(match.home.score ?? "–") – \(match.away.score ?? "–")"
        case .cricket:
            if let last = match.innings.last { "\(last.runs)/\(last.wickets)" } else { "vs" }
        }
    }

    private func teamColumn(_ team: TeamLine, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(team.short)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.primaryText)
            Text(team.name)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
            if match.sport == .cricket, let score = team.score {
                Text(score)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }

    @ViewBuilder
    private func statusBadge(stale: Bool) -> some View {
        let live = match.phase == .live && !stale
        let text: String = {
            if stale && match.phase.isInPlay { return "Stale" }
            switch match.phase {
            case .live:
                if match.sport == .cricket, let overs = match.innings.last?.overs { return "LIVE · \(LiveSportsFeature.overs(overs)) ov" }
                return "LIVE · \(match.clock ?? match.status)"
            case .interval: return match.sport == .football ? match.status : "Break"
            case .finished: return match.sport == .football ? "FT" : "Result"
            case .scheduled: return match.startDate.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Upcoming"
            case .interrupted: return match.status
            }
        }()
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(live ? Color(red: 1, green: 0.35, blue: 0.4) : (stale ? ActivityTone.warning.color : Theme.secondaryText))
            .lineLimit(1)
    }

    private var detailLine: String {
        switch match.sport {
        case .football:
            let recent = match.events.suffix(3).reversed().map { event -> String in
                let icon = switch event.kind {
                case .goal, .penalty, .ownGoal: "⚽︎"
                case .redCard: "🟥"
                case .yellowCard: "🟨"
                default: "•"
                }
                return "\(icon) \(event.player ?? event.team ?? "") \(event.time ?? "")"
            }
            return recent.isEmpty ? (match.competition ?? match.status) : recent.joined(separator: "  ")
        case .cricket:
            return match.status
        }
    }
}

private struct SportsBrowseView: View {
    let service: LiveSportsService
    let canClose: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Matches now")
                    .font(Theme.Font.compactTitle)
                    .foregroundStyle(Theme.primaryText)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                Spacer()
                IslandIconButton(symbol: "arrow.clockwise", size: 10, frame: 20, tint: Theme.secondaryText, help: "Reload list") {
                    service.loadBrowse()
                }
                if canClose {
                    IslandIconButton(symbol: "xmark", size: 9.5, frame: 20, tint: Theme.secondaryText, help: "Done", action: close)
                }
            }
            content
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        switch service.browseState {
        case .loaded(let date): "Listed \(date.formatted(date: .omitted, time: .shortened)) · follow up to \(LiveSportsService.maxFollowed)"
        default: ""
        }
    }

    @ViewBuilder
    private var content: some View {
        switch service.browseState {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading matches…").font(Theme.Font.body).foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            Text(message)
                .font(Theme.Font.body)
                .foregroundStyle(ActivityTone.warning.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            if service.browse.isEmpty {
                Text("No matches in play right now.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(service.browse) { match in
                            BrowseRow(match: match, isFollowed: service.isFollowed(match.id)) {
                                service.toggleFollow(match)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct BrowseRow: View {
    let match: SportsMatch
    let isFollowed: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: match.sport.symbolName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.purpleLight)
                .frame(width: 16)
            Text(match.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
            Text("\(match.home.score ?? "")\(match.home.score == nil ? "" : " – ")\(match.away.score ?? "")")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 4)
            Text(match.competition ?? "")
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
            Button(isFollowed ? "Following" : "Follow", action: toggle)
                .buttonStyle(IslandCapsuleButtonStyle())
                .controlSize(.small)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
    }
}
