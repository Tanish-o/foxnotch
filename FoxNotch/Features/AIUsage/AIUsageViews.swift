import SwiftUI

/// Expanded AI usage: one card per provider found on this Mac, then any
/// API-key providers as cards of their own.
struct AIUsageExpandedView: View {
    let service: AIUsageService
    let agents: AIAgentUsageService
    let feature: AIUsageFeature

    var body: some View {
        let providers = service.configuredProviders
        if agents.cards.isEmpty && providers.isEmpty {
            if agents.hasDiscovered {
                IslandMessageView(
                    symbol: "sparkle.magnifyingglass",
                    title: "No AI agents found",
                    message: "FOXNOTCH looks for Claude Code, Codex, Gemini CLI and AI apps in their usual install locations. API-key providers can be added in Settings › Activities.",
                    actionTitle: "Settings",
                    action: { AppCommands.openSettings() }
                )
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 6) {
                if !feature.tasks.tasks.isEmpty {
                    AIAgentTaskPanel(monitor: feature.tasks, task: feature.panelTask) { feature.selectTask($0) }
                        .frame(height: AIAgentTaskPanel.height(taskCount: feature.tasks.tasks.count))
                }
                AIProviderGrid(
                    service: agents,
                    selectedID: feature.selectedAgentID,
                    select: { feature.select($0) },
                    extraIDs: providers.map(\.id),
                    extraTile: { id in
                        if let provider = providers.first(where: { $0.id == id }) {
                            AIUsageRow(provider: provider, state: service.states[provider.id], isTile: true)
                        }
                    },
                    extraDetail: { id in
                        if let provider = providers.first(where: { $0.id == id }) {
                            AIUsageRow(provider: provider, state: service.states[provider.id])
                        }
                    }
                )
            }
            .padding(.vertical, 2)
        }
    }
}

private struct AIUsageRow: View {
    let provider: any AIUsageProvider
    let state: AIUsageState?
    /// The compact tile in the grid (spend, bar, one line).
    var isTile = false

    var body: some View {
        if isTile { tile } else { card }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: provider.symbolName)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(tint.opacity(0.16)))
                Text(provider.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 2)
                Text(snapshot?.spendUSD.map(AIUsageFormat.usd) ?? "—")
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(snapshot == nil ? Theme.secondaryText : Theme.primaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
            if let fraction = snapshot?.usedFraction {
                AIUsageBar(fraction: fraction, tint: tint)
            } else {
                Capsule().fill(Theme.wash(0.06)).frame(height: 5)
            }
            HStack(spacing: 4) {
                if isError {
                    Image(systemName: "clock.badge.exclamationmark")
                        .foregroundStyle(ActivityTone.warning.color)
                }
                Text(tileStatus)
            }
            .font(.system(size: 9.5))
            .foregroundStyle(Theme.tertiaryText)
            .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.wash(0.09), lineWidth: 0.75))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows details")
    }

    /// A few words: what's left of the budget, or the state.
    private var tileStatus: String {
        guard let snapshot else { return state == .loading ? "Checking…" : "Unavailable" }
        if isError { return "Outdated" }
        if snapshot.level == .limitReached { return "Limit reached" }
        if let remaining = snapshot.remainingUSD { return "\(AIUsageFormat.usd(remaining)) left" }
        return "API key · spend"
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: provider.symbolName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.16)))

                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Text(snapshot?.periodLabel ?? "API Key")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("API")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(tint.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(tint.opacity(0.3), lineWidth: 0.5))
                    .fixedSize()
            }
            .padding(.trailing, 26)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Spend")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.primaryText.opacity(0.9))
                    Spacer()
                    Text(headline)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(Theme.primaryText)
                        .contentTransition(.numericText())
                }
                if let fraction = snapshot?.usedFraction {
                    AIUsageBar(fraction: fraction, tint: tint)
                }
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(isError ? ActivityTone.warning.color : Theme.tertiaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: .infinity, alignment: .top)

            HStack(spacing: 5) {
                if let snapshot {
                    if isError {
                        Image(systemName: "clock.badge.exclamationmark")
                            .foregroundStyle(ActivityTone.warning.color)
                        Text("Outdated · \(AIAgentFormat.updated(snapshot.fetchedAt))")
                    } else {
                        Text("Updated \(AIAgentFormat.updated(snapshot.fetchedAt))")
                    }
                } else {
                    Text(state == .loading ? "Checking…" : "Unavailable")
                }
                Spacer(minLength: 4)
            }
            .font(.system(size: 9))
            .foregroundStyle(Theme.tertiaryText)
            .lineLimit(1)
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.wash(0.09), lineWidth: 0.75))
    }

    private var snapshot: AIUsageSnapshot? {
        switch state {
        case .loaded(let snapshot): snapshot
        case .failed(_, let last): last
        default: nil
        }
    }

    private var isError: Bool {
        if case .failed = state { return true }
        return false
    }

    private var tint: Color {
        switch snapshot?.level {
        case .warning: ActivityTone.warning.color
        case .limitReached: ActivityTone.critical.color
        default: AIProviderStyle.accent(provider.id)
        }
    }

    private var headline: String {
        guard let snapshot else { return state == .loading ? "…" : "Unavailable" }
        return snapshot.spendUSD.map(AIUsageFormat.usd) ?? "Unavailable"
    }

    private var detail: String {
        if case .failed(let message, _) = state { return message }
        guard let snapshot else { return state == .loading ? "Loading…" : "Usage unavailable" }
        var parts: [String] = []
        if snapshot.level == .limitReached { parts.append("Limit reached") }
        if let remaining = snapshot.remainingUSD, let limit = snapshot.limitUSD {
            parts.append("\(AIUsageFormat.usd(remaining)) of \(AIUsageFormat.usd(limit)) left")
        } else {
            parts.append("Limit: Unavailable")
        }
        if let tokens = snapshot.tokens { parts.append(AIUsageFormat.tokens(tokens)) }
        if let reset = snapshot.resetDescription { parts.append(reset) }
        if let asOf = snapshot.dataAsOf { parts.append("data to \(asOf.formatted(date: .omitted, time: .shortened))") }
        parts.append(contentsOf: snapshot.notes)
        return parts.joined(separator: " · ")
    }
}
