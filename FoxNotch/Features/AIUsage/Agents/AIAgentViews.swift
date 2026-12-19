import SwiftUI

/// Compact provider tiles in a widget-style grid: three per row, six
/// visible at once (more scroll). A tile shows only the essentials; clicking
/// it selects the provider (shown in the collapsed island) and expands it in
/// place with every usage window, reset times, account details and
/// explanations. API-key providers get the same tile and expansion.
struct AIProviderGrid<ExtraTile: View, ExtraDetail: View>: View {
    let service: AIAgentUsageService
    let selectedID: String?
    let select: (String) -> Void
    /// API-key providers after the agents, by id.
    var extraIDs: [String] = []
    @ViewBuilder var extraTile: (String) -> ExtraTile
    @ViewBuilder var extraDetail: (String) -> ExtraDetail

    static var spacing: CGFloat { 6 }
    static var columns: Int { 3 }
    static var tileHeight: CGFloat { 76 }
    static var visibleRows: Int { 2 }

    /// Height for `count` tiles, or for one expanded provider.
    static func height(count: Int, expanded: Bool, history: CGFloat) -> CGFloat {
        if expanded { return 172 + history }
        let rows = min(visibleRows, max(1, (count + columns - 1) / columns))
        return CGFloat(rows) * tileHeight + CGFloat(rows - 1) * spacing
    }

    var body: some View {
        let allIDs = service.cards.map(\.id) + extraIDs
        if let id = service.expandedCardID, allIDs.contains(id) {
            expanded(id)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
        } else {
            grid
                .transition(.opacity)
        }
    }

    private var grid: some View {
        let count = service.cards.count + extraIDs.count
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: Self.columns),
                      spacing: Self.spacing) {
                ForEach(service.cards) { card in
                    AIProviderCardView(card: card, service: service, isSelected: card.id == selectedID, style: .tile)
                        .frame(height: Self.tileHeight)
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture {
                            select(card.id)
                            expand(card.id)
                        }
                }
                ForEach(extraIDs, id: \.self) { id in
                    extraTile(id)
                        .frame(height: Self.tileHeight)
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .onTapGesture { expand(id) }
                }
            }
        }
        .scrollDisabled(count <= Self.columns * Self.visibleRows)
    }

    @ViewBuilder
    private func expanded(_ id: String) -> some View {
        ZStack(alignment: .topTrailing) {
            if let card = service.card(id) {
                AIProviderCardView(card: card, service: service, isSelected: card.id == selectedID, style: .expanded)
            } else {
                extraDetail(id)
            }
            IslandIconButton(symbol: "xmark", size: 10, frame: 22, tint: Theme.secondaryText, help: "Back to all providers") {
                expand(nil)
            }
            .padding(6)
        }
    }

    private func expand(_ id: String?) {
        withAnimation(.smooth(duration: 0.25)) { service.expandedCardID = id }
    }
}

/// One provider: header (icon, name, account, plan), usage windows with
/// remaining percentage and reset countdown, and when it was updated.
struct AIProviderCardView: View {
    let card: AIProviderCard
    let service: AIAgentUsageService
    let isSelected: Bool
    /// A compact tile in the grid, or the expanded provider.
    enum Style { case tile, expanded }
    var style: Style = .tile

    private var accent: Color { AIProviderStyle.accent(card.id) }

    var body: some View {
        Group {
            switch style {
            case .tile: tile
            case .expanded: expandedBody
            }
        }
        .background(
            RoundedRectangle(cornerRadius: style == .tile ? 12 : 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: style == .tile ? 12 : 14, style: .continuous)
                .strokeBorder(isSelected ? accent.opacity(0.55) : Theme.wash(0.09), lineWidth: isSelected ? 1 : 0.75)
        )
        .animation(.smooth(duration: 0.25), value: isSelected)
        .accessibilityElement(children: style == .tile ? .combine : .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(style == .tile ? "Shows details" : "")
    }

    // MARK: Tile

    /// Icon, name, running dot and the main figure; a bar; one short line.
    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                AIProviderIcon(card: card, accent: accent, size: 20)
                Text(card.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if card.isRunning {
                    Circle().fill(ActivityTone.positive.color).frame(width: 5, height: 5)
                        .help("Running")
                }
                Spacer(minLength: 2)
                Text(tileFigure)
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(tightest.map { windowTint($0) } ?? Theme.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
            if let window = tightest {
                AIUsageBar(fraction: window.remainingPercent / 100, tint: windowTint(window))
                    .opacity(isOutdated ? 0.55 : 1)
            } else {
                Capsule().fill(Theme.wash(0.06)).frame(height: 5)
            }
            HStack(spacing: 4) {
                if isOutdated {
                    Image(systemName: "clock.badge.exclamationmark")
                        .foregroundStyle(ActivityTone.warning.color)
                }
                tileStatus
            }
            .font(.system(size: 9.5))
            .foregroundStyle(Theme.tertiaryText)
            .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The window with the least left: what matters most at a glance.
    private var tightest: AIAgentUsage.Window? {
        card.usage.usage?.windows.min { $0.remainingPercent < $1.remainingPercent }
    }

    private func windowTint(_ window: AIAgentUsage.Window) -> Color {
        if window.usedPercent >= 100 { return ActivityTone.critical.color }
        if window.usedPercent >= 90 { return ActivityTone.warning.color }
        return accent
    }

    private var tileFigure: String {
        if let window = tightest { return "\(Int(window.remainingPercent.rounded()))%" }
        if let history = shownHistory { return AIUsageHistoryFormat.tokens(history.today.tokens.total) }
        if let tokens = card.usage.usage?.lifetimeTokens { return AIUsageFormat.tokens(tokens) }
        return "—"
    }

    @ViewBuilder
    private var tileStatus: some View {
        if let window = tightest {
            if let reset = window.resetsAt {
                TimelineView(.everyMinute) { _ in
                    Text("\(window.label) · \(AIAgentFormat.reset(reset))")
                }
            } else {
                Text("\(window.label) left")
            }
        } else if shownHistory != nil {
            Text("Tokens today")
        } else if card.usage.usage?.lifetimeTokens != nil {
            Text("Tokens, all time")
        } else {
            Text(shortState)
        }
    }

    /// A few words for a provider with no usage figures.
    private var shortState: String {
        switch card.usage {
        case .loading: "Checking…"
        case .waiting: "Waiting for usage"
        case .needsConnection: "Not connected"
        case .needsSignIn: "Signed out"
        case .failed: "Unavailable"
        case .notSupported: "No usage data"
        case .loaded: "No limits"
        }
    }

    // MARK: Expanded

    /// Header; every window with its reset time beside the account details
    /// and explanations; freshness.
    private var expandedBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
                .padding(.trailing, 26)
            HStack(alignment: .top, spacing: 14) {
                usageSection
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                Rectangle().fill(Theme.wash(0.08)).frame(width: 0.75)
                ScrollView(.vertical, showsIndicators: false) {
                    details
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            footer
        }
        .padding(11)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            AIProviderIcon(card: card, accent: accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(card.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text(card.accountName ?? subtitleFallback)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(card.accountName ?? "")
            }
            Spacer(minLength: 4)
            if let plan = card.plan {
                Text(plan)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(accent.opacity(0.3), lineWidth: 0.5))
                    .fixedSize()
            }
        }
    }

    private var subtitleFallback: String {
        switch card.auth {
        case .signedIn(let method): method ?? "Signed in"
        case .signedOut: "Not signed in"
        case .unknown: card.components.map(\.name).joined(separator: " · ")
        }
    }

    // MARK: Usage

    private var canConnect: Bool {
        card.id == "anthropic" && ClaudeStatusLineBridge.state == .available
    }

    private var isConnectedBridge: Bool {
        card.id == "anthropic" && ClaudeStatusLineBridge.state == .connected
    }

    private var connectHelp: String {
        "Adds FOXNOTCH as Claude Code's status line (~/.claude/settings.json). Disconnect any time."
    }

    /// Today's tokens from local history, when there are any this week.
    private var shownHistory: AgentUsageSummary? {
        guard let history = card.history, history.week.tokens.total > 0 else { return nil }
        return history
    }

    /// Plan limits first; then, kept apart, today's tokens from this Mac's
    /// agent logs.
    private var usageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            limitsSection
            if let history = shownHistory {
                AIUsageTokenLine(history: history, accent: accent)
            }
        }
    }

    @ViewBuilder
    private var limitsSection: some View {
        if let usage = card.usage.usage, !usage.windows.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(usage.windows.prefix(shownHistory == nil ? 4 : 3), id: \.label) { window in
                    AIUsageWindowRow(window: window, accent: accent, dimmed: isOutdated)
                }
            }
        } else if let usage = card.usage.usage, (usage.lifetimeTokens != nil || !usage.notes.isEmpty) {
            VStack(alignment: .leading, spacing: 6) {
                if let tokens = usage.lifetimeTokens {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Tokens")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.primaryText.opacity(0.9))
                        Spacer()
                        Text(AIUsageFormat.tokens(tokens))
                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                            .foregroundStyle(accent)
                    }
                }
                ForEach(usage.notes.prefix(2), id: \.self) { note in
                    Text(note)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if canConnect {
                    Button("Connect") { service.connect(card.id) }
                        .buttonStyle(AIAccentButtonStyle(accent: accent))
                        .help(connectHelp)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text(usageTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.primaryText.opacity(0.85))
                Text(usageMessage)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(shownHistory == nil ? 4 : 3)
                    .fixedSize(horizontal: false, vertical: true)
                if case .needsConnection = card.usage {
                    Button("Connect") { service.connect(card.id) }
                        .buttonStyle(AIAccentButtonStyle(accent: accent))
                        .help(connectHelp)
                }
            }
        }
    }

    private var usageTitle: String {
        switch card.usage {
        case .loading: "Checking usage…"
        case .waiting: "Waiting for usage"
        case .needsConnection: "Usage not connected"
        case .needsSignIn: "Sign in to see usage"
        case .failed: "Usage unavailable"
        case .notSupported: "Usage unavailable"
        case .loaded: "No limits reported"
        }
    }

    private var usageMessage: String {
        switch card.usage {
        case .notSupported(let reason), .needsConnection(let reason), .waiting(let reason): reason
        case .needsSignIn: "\(card.name) is installed but not signed in."
        case .failed(let message, _): message
        case .loading: "Asking \(card.name)…"
        case .loaded: "\(card.name) reported no usage windows for this plan."
        }
    }

    // MARK: Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let history = card.history {
                AIUsageHistoryDetails(history: history, accent: accent)
            } else {
                if let usage = card.usage.usage, !usage.accountDays.isEmpty {
                    AIUsageAccountDays(usage: usage, accent: accent)
                }
                ForEach(card.components) { component in
                    detailLine(component.name, componentState(component))
                }
                detailLine("Sign-in", authText)
                if let usage = card.usage.usage {
                    if let tokens = usage.lifetimeTokens {
                        detailLine("All-time", AIUsageFormat.tokens(tokens))
                    }
                    ForEach(usage.notes, id: \.self) { note in
                        Text(note).font(.system(size: 9.5)).foregroundStyle(Theme.secondaryText).lineLimit(1)
                    }
                    detailLine("Source", usage.source)
                }
                if AgentUsageSource.forProvider(card.id) != nil, !service.localHistoryEnabled {
                    Text("Token history: Settings › AI Agents")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            HStack(spacing: 6) {
                Button("Check again") {
                    ClaudeLiveLimits.shared.retrySoon()
                    service.discover()
                    service.refresh()
                    service.refreshHistory(force: true)
                }
                .buttonStyle(AIAccentButtonStyle(accent: accent))
                if isConnectedBridge {
                    Button("Disconnect") { service.disconnect(card.id) }
                        .buttonStyle(AIAccentButtonStyle(accent: Theme.secondaryText))
                        .help("Disconnects FOXNOTCH from this provider's settings.")
                }
            }
            .padding(.top, 2)
        }
    }

    private func detailLine(_ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(value)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.system(size: 9.5))
    }

    private func componentState(_ component: AIAgentComponent) -> String {
        var parts = ["Installed"]
        switch component.executableWorks {
        case true?: parts.append("runs")
        case false?: parts.append("doesn't start")
        case nil: break
        }
        if component.running == true { parts.append("open now") }
        return parts.joined(separator: " · ")
    }

    private var authText: String {
        switch card.auth {
        case .signedIn(let method): method.map { "Signed in (\($0))" } ?? "Signed in"
        case .signedOut: "Not signed in"
        case .unknown: "Can't tell"
        }
    }

    // MARK: Footer

    private var isOutdated: Bool {
        guard let usage = card.usage.usage else { return false }
        if case .failed = card.usage { return true }
        return Date().timeIntervalSince(usage.asOf) > AIAgentUsageService.usageOutdatedAfter
    }

    private static func freshnessHelp(_ freshness: AIAgentUsage.Freshness) -> String {
        switch freshness {
        case .live: "asked just now"
        case .cached: "saved by Claude Code's status line; true at the time shown"
        case .sessionLog: "the newest reading the agent wrote in its session log; true at the time shown"
        case .local: "local counts, no plan limits"
        }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            if let usage = card.usage.usage {
                if isOutdated {
                    Image(systemName: "clock.badge.exclamationmark")
                        .foregroundStyle(ActivityTone.warning.color)
                    Text("Outdated · \(AIAgentFormat.updated(usage.asOf))")
                } else {
                    Text("\(usage.freshness.label) · \(AIAgentFormat.updated(usage.asOf))")
                        .help("\(usage.source): \(Self.freshnessHelp(usage.freshness))")
                }
            } else if let checked = card.lastChecked {
                Text("\(card.executableWorks == false ? "Doesn't start" : "Updated") \(AIAgentFormat.updated(checked))")
            } else {
                Text(card.executableWorks == false ? "Installed · doesn't start" : "Installed")
            }
            Spacer(minLength: 4)
            if card.isRunning {
                Circle().fill(ActivityTone.positive.color).frame(width: 5, height: 5)
                Text("Running")
            }
        }
        .font(.system(size: 9))
        .foregroundStyle(Theme.tertiaryText)
        .lineLimit(1)
    }
}

/// "Session · resets in 2h 14m      77% left" and a bar of what's left.
private struct AIUsageWindowRow: View {
    let window: AIAgentUsage.Window
    let accent: Color
    let dimmed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(window.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.primaryText.opacity(0.9))
                if let reset = window.resetsAt {
                    TimelineView(.everyMinute) { _ in
                        Text("· \(AIAgentFormat.reset(reset))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Text("\(Int(window.remainingPercent.rounded()))%")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(tint)
                + Text(" left")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            AIUsageBar(fraction: window.remainingPercent / 100, tint: tint)
        }
        .opacity(dimmed ? 0.55 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(window.label): \(Int(window.remainingPercent.rounded())) percent left")
    }

    /// The provider's colour, turning amber / red as the window runs out.
    private var tint: Color {
        if window.usedPercent >= 100 { return ActivityTone.critical.color }
        if window.usedPercent >= 90 { return ActivityTone.warning.color }
        return accent
    }
}

private struct AIProviderIcon: View {
    let card: AIProviderCard
    let accent: Color
    var size: CGFloat = 26

    var body: some View {
        Group {
            if let app = card.appComponent {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.installation.location.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size - 2, height: size - 2)
            } else {
                Image(systemName: card.symbolName)
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(accent.opacity(0.16)))
            }
        }
        .frame(width: size, height: size)
    }
}

struct AIAccentButtonStyle: ButtonStyle {
    let accent: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(accent.opacity(configuration.isPressed ? 0.28 : 0.16)))
    }
}

struct AIUsageBar: View {
    var fraction: Double
    var tint: Color

    var body: some View {
        GeometryReader { geo in
            let clamped = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.wash(0.1))
                Capsule()
                    .fill(tint)
                    .frame(width: max(geo.size.width * clamped, clamped > 0 ? 4 : 0))
            }
        }
        .frame(height: 5)
    }
}

enum AIAgentFormat {
    static func reset(_ date: Date) -> String {
        let interval = date.timeIntervalSinceNow
        if interval <= 0 { return "resetting" }
        if interval < 24 * 3600 {
            return "resets in " + Duration.seconds(interval).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2))
        }
        if interval < 7 * 24 * 3600 {
            return "resets " + date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return "resets " + date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func updated(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

// MARK: - Collapsed island

/// Left of the notch: a gauge in the selected provider's colour.
struct AIAgentCompactLeading: View {
    let service: AIAgentUsageService
    let selectedID: () -> String?

    var body: some View {
        let card = service.card(selectedID())
        let usage = card?.usage.usage
        Image(systemName: usage?.level == .limitReached ? "exclamationmark.octagon.fill" : "gauge.with.dots.needle.33percent")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(AIAgentCompactTint.color(card))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .help(card?.name ?? "AI usage")
    }
}

/// Right of the notch: what's left of the selected provider's tightest
/// window.
struct AIAgentCompactTrailing: View {
    let service: AIAgentUsageService
    let selectedID: () -> String?

    var body: some View {
        let card = service.card(selectedID())
        let usage = card?.usage.usage
        let todayTokens: Int? = {
            guard let total = card?.history?.today.tokens.total, total > 0 else { return nil }
            return total
        }()
        let mainWindowText: String? = usage?.mainWindow.map { window in
            "\(Int(window.remainingPercent.rounded()))%"
        }
        let todayTokensText: String? = todayTokens.map { AIUsageHistoryFormat.tokens($0) }
        let lifetimeText: String? = usage?.lifetimeTokens.map { tokens in
            tokens.formatted(.number.notation(.compactName))
        }
        let text: String = mainWindowText ?? todayTokensText ?? lifetimeText ?? "—"
        Text(text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(AIAgentCompactTint.color(card))
            .contentTransition(.numericText())
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 10)
            .help(usage?.mainWindow != nil
                ? "Left in the current \(usage?.mainWindow?.label.lowercased() ?? "") window"
                : todayTokens != nil ? "\(card?.name ?? "AI") tokens today on this Mac" : (card?.name ?? "AI usage"))
    }
}

private enum AIAgentCompactTint {
    static func color(_ card: AIProviderCard?) -> Color {
        switch card?.usage.usage?.level {
        case .warning: ActivityTone.warning.color
        case .limitReached: ActivityTone.critical.color
        default: card.map { AIProviderStyle.accent($0.id) } ?? Theme.purpleLight
        }
    }
}
