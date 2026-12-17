import SwiftUI

/// How token usage and cost are written in the island. Kept apart from
/// plan limits everywhere: limits are what the provider allows, tokens are
/// what this Mac's agents recorded, and cost is an estimate at API list
/// prices (or OpenCode's own figure), never a bill.
enum AIUsageHistoryFormat {
    static func tokens(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }

    /// "≈$3.40", "≈$3.40+" when some models have no price, nil when none has.
    static func cost(_ total: AgentUsageSummary.Total) -> String? {
        guard total.tokens.total > 0, !total.isUnpriced else { return nil }
        let amount = total.costUSD.formatted(.currency(code: "USD").precision(.fractionLength(total.costUSD < 10 ? 2 : 0)))
        return "≈" + amount + (total.isPartlyPriced ? "+" : "")
    }

    static func costCaption(_ source: AgentUsageSource) -> String {
        source == .opencode ? "OpenCode's cost figure" : "API-equivalent estimate, not a bill"
    }

    static func unpricedCaption(_ source: AgentUsageSource) -> String {
        switch source {
        case .codex: "No verified OpenAI price yet"
        case .gemini: "No verified Google price yet"
        case .opencode: "OpenCode recorded no cost"
        case .claude: "No price for this model"
        }
    }

    /// Short model names for tight rows: "claude-opus-5-5" → "opus-5-5".
    static func shortModel(_ name: String) -> String {
        var name = name
        for prefix in ["claude-", "anthropic/", "openai/", "google/"] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        return name
    }

    static func weekday(_ day: String) -> String {
        guard let date = dayDate(day) else { return "" }
        return String(date.formatted(.dateTime.weekday(.narrow)))
    }

    static func dayDate(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

/// One line under the limits: "Today 1.2M tokens · ≈$3.40".
struct AIUsageTokenLine: View {
    let history: AgentUsageSummary
    let accent: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "number")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(accent.opacity(0.8))
            Text("Today")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.primaryText.opacity(0.85))
            Text(AIUsageHistoryFormat.tokens(history.today.tokens.total))
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(accent)
            + Text(" tokens")
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.tertiaryText)
            Spacer(minLength: 4)
            if let cost = AIUsageHistoryFormat.cost(history.today) {
                Text(cost)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .help(AIUsageHistoryFormat.costCaption(history.source))
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Today \(history.today.tokens.total) tokens\(AIUsageHistoryFormat.cost(history.today).map { ", about \($0)" } ?? "")")
    }
}

/// The flipped card's history: totals, the last 7 days, models and how
/// the tokens split.
struct AIUsageHistoryDetails: View {
    let history: AgentUsageSummary
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                total("Today", history.today)
                total("7 days", history.week)
                total("30 days", history.month)
            }
            AIUsageDayBars(values: history.days.map { .init(day: $0.day, tokens: $0.total.tokens.total) }, accent: accent)
                .frame(height: 18)
            if let cost = AIUsageHistoryFormat.cost(history.week) {
                line("7-day cost", "\(cost) · \(AIUsageHistoryFormat.costCaption(history.source))")
            } else if history.week.tokens.total > 0 {
                line("Cost", AIUsageHistoryFormat.unpricedCaption(history.source))
            }
            if !history.models.isEmpty {
                line("Models", history.models.prefix(2).map { model in
                    let share = history.month.tokens.total > 0
                        ? Int((Double(model.total.tokens.total) / Double(history.month.tokens.total) * 100).rounded()) : 0
                    return "\(AIUsageHistoryFormat.shortModel(model.name)) \(share)%"
                }.joined(separator: " · "))
            }
            let tokens = history.week.tokens
            line("In / out", "\(AIUsageHistoryFormat.tokens(tokens.input)) / \(AIUsageHistoryFormat.tokens(tokens.output))"
                + (tokens.reasoning > 0 ? " (\(AIUsageHistoryFormat.tokens(tokens.reasoning)) reasoning)" : ""))
            if tokens.cacheRead + tokens.allCacheWrites > 0 {
                line("Cache", "\(AIUsageHistoryFormat.tokens(tokens.cacheRead)) read · \(AIUsageHistoryFormat.tokens(tokens.allCacheWrites)) written")
            }
            if let project = history.projects.first {
                line("Top project", "\(project.name) · \(AIUsageHistoryFormat.tokens(project.total.tokens.total))")
            }
        }
    }

    private func total(_ title: String, _ total: AgentUsageSummary.Total) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            Text(AIUsageHistoryFormat.tokens(total.tokens.total))
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(Theme.tertiaryText).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).foregroundStyle(Theme.secondaryText).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 9))
    }
}

/// Codex's own account-wide daily tokens (every device).
struct AIUsageAccountDays: View {
    let usage: AIAgentUsage
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Account, all devices")
                Spacer()
                if let today = usage.accountDays.last {
                    Text("\(AIUsageHistoryFormat.tokens(today.tokens)) on \(AIUsageHistoryFormat.weekday(today.day))")
                }
            }
            .font(.system(size: 9))
            .foregroundStyle(Theme.tertiaryText)
            AIUsageDayBars(values: usage.accountDays.suffix(7).map { .init(day: $0.day, tokens: $0.tokens) }, accent: accent)
                .frame(height: 20)
        }
    }
}

/// Small bars, one per day, with the weekday under each.
struct AIUsageDayBars: View {
    struct Value: Identifiable {
        var id: String { day }
        var day: String
        var tokens: Int
    }

    let values: [Value]
    let accent: Color

    var body: some View {
        let peak = max(values.map(\.tokens).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(values) { value in
                VStack(spacing: 1) {
                    GeometryReader { geo in
                        let fraction = CGFloat(value.tokens) / CGFloat(peak)
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(value.tokens > 0 ? accent.opacity(0.85) : Theme.wash(0.12))
                                .frame(height: value.tokens > 0 ? max(2, geo.size.height * fraction) : 1.5)
                        }
                    }
                    Text(AIUsageHistoryFormat.weekday(value.day))
                        .font(.system(size: 7, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .help("\(value.day): \(value.tokens.formatted()) tokens")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tokens per day: " + values.map { "\($0.day) \($0.tokens)" }.joined(separator: ", "))
    }
}
