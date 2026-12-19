import AppKit

/// Keeps one card per AI provider found on this Mac, and its state current.
///
/// - One card per provider: all its parts (CLI, app) are merged, keyed by
///   a stable provider id. Rescans update cards in place; a part found in
///   several directories counts once (first match, by resolved path).
/// - Discovery (file checks only) runs at launch and when the section
///   opens, if older than 10 minutes.
/// - Sign-in, account and usage refresh at launch, when the section opens
///   (if older than 5 minutes) and every 30 minutes. Refreshes never
///   overlap, and a failed refresh never changes what is installed or
///   signed in: it only marks usage as failed, keeping the last numbers
///   (shown as outdated).
/// Everything stays on this Mac: FOXNOTCH sends nothing anywhere itself.
@MainActor
@Observable
final class AIAgentUsageService {
    private(set) var cards: [AIProviderCard] = []
    private(set) var hasDiscovered = false
    /// The provider open in the AI Agents view (agent card or API-key
    /// provider id); nil shows every provider's tile. Not saved.
    var expandedCardID: String?
    /// Last time any provider reported usage successfully.
    private(set) var lastSuccess: Date?
    private(set) var isRefreshing = false

    @ObservationIgnored var onLevelChange: ((AIProviderCard, AIAgentUsage) -> Void)?
    @ObservationIgnored private var lastLevels: [String: AIUsageSnapshot.Level] = [:]
    @ObservationIgnored private var lastDiscovery: Date?
    @ObservationIgnored private var lastRefresh: Date?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// `--version` results by resolved executable path.
    @ObservationIgnored private var executableChecks: [String: Bool] = [:]

    @ObservationIgnored private var distributedObservers: [NSObjectProtocol] = []

    /// Token history from the agents' own local logs (opt-in, Settings ›
    /// AI Agents). Set by the feature from the user's setting.
    var localHistoryEnabled = false {
        didSet {
            guard localHistoryEnabled != oldValue else { return }
            if localHistoryEnabled {
                refreshHistory(force: true)
            } else {
                // Off means forgotten: the saved history is deleted (off the
                // main thread: a scan may still hold the archive).
                let store = archive
                Task.detached(priority: .utility) { store.clear() }
                summaries = [:]
                for index in cards.indices where cards[index].history != nil { cards[index].history = nil }
            }
        }
    }
    private(set) var isReadingHistory = false
    private(set) var lastHistoryScan: Date?
    let archive = AgentUsageArchive(
        directory: AppIdentity.supportDirectory.appending(path: "agent-usage", directoryHint: .isDirectory)
    )
    @ObservationIgnored private var summaries: [AgentUsageSource: AgentUsageSummary] = [:]
    /// Logs are read at most this often (agent hook events ask more often).
    static let historyMinimumGap: TimeInterval = 60

    static let rediscoverAfter: TimeInterval = 10 * 60
    static let staleAfter: TimeInterval = 5 * 60
    static let backgroundInterval: TimeInterval = 30 * 60
    private static let clockKey = "ai-usage.agents"
    /// Usage older than this is shown as outdated.
    static let usageOutdatedAfter: TimeInterval = 60 * 60

    func start() {
        Connectivity.shared.start()
        ClaudeStatusLineBridge.refreshCommandPathIfNeeded()
        discover()
        refresh()
        // On the shared background clock (one timer for all slow checks).
        CoarseClock.shared.schedule(Self.clockKey, every: Self.backgroundInterval) { [weak self] in
            self?.refresh()
        }
        if observers.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateRunning() }
                })
            }
        }
        if distributedObservers.isEmpty {
            let dnc = DistributedNotificationCenter.default()
            distributedObservers.append(dnc.addObserver(
                forName: ClaudeStatusLineBridge.updatedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let card = self.card("anthropic") else { return }
                    Task { @MainActor [weak self] in await self?.refresh(card) }
                }
            })
            distributedObservers.append(dnc.addObserver(
                forName: AgentHookBridge.notificationName,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.refreshHistory()
                    for id in ["anthropic", "google"] {
                        if let card = self.card(id) {
                            Task { @MainActor [weak self] in await self?.refresh(card) }
                        }
                    }
                }
            })
        }
    }

    #if DEBUG
    /// Self-tests only: fixed cards, with no discovery or refresh.
    func debugInject(_ cards: [AIProviderCard]) {
        self.cards = cards
        hasDiscovered = true
        lastDiscovery = .now
        lastRefresh = .now
    }
    #endif

    func stop() {
        CoarseClock.shared.cancel(Self.clockKey)
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
        distributedObservers.forEach(DistributedNotificationCenter.default().removeObserver)
        distributedObservers.removeAll()
    }

    /// The AI Usage section opened.
    func sectionOpened() {
        refreshHistory()
        if let lastDiscovery, Date().timeIntervalSince(lastDiscovery) < Self.rediscoverAfter {
            updateRunning()
        } else {
            discover()
        }
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < Self.staleAfter {
            // Always re-check local Claude & Gemini caches if waiting or needsConnection.
            for id in ["anthropic", "google"] {
                if let providerCard = card(id) {
                    switch providerCard.usage {
                    case .waiting, .needsConnection, .loaded:
                        Task { @MainActor [weak self] in await self?.refresh(providerCard) }
                    default: break
                    }
                }
            }
            return
        }
        refresh()
    }

    func card(_ id: String?) -> AIProviderCard? {
        guard let id else { return nil }
        return cards.first { $0.id == id }
    }

    // MARK: Discovery

    func discover() {
        lastDiscovery = Date()
        let processes = RunningProcesses.capture()
        var found: [AIProviderCard] = []
        for provider in AIAgentRegistry.providers {
            var components: [AIAgentComponent] = []
            var seen = Set<String>()
            for part in provider.parts {
                guard let installation = part.locate(), seen.insert(installation.resolved.path).inserted else { continue }
                components.append(AIAgentComponent(
                    id: part.id,
                    name: part.name,
                    kind: part.kind,
                    installation: installation,
                    executableWorks: part.kind == .commandLine ? executableChecks[installation.resolved.path] : nil,
                    running: part.isRunning(installation, processes: processes)
                ))
            }
            guard !components.isEmpty else { continue }
            // Update the existing card: keep sign-in, account and usage.
            var card = cards.first { $0.id == provider.id } ?? AIProviderCard(
                id: provider.id,
                name: provider.name,
                symbolName: provider.symbolName,
                components: [],
                usage: Self.initialUsage(provider.parts.filter { part in components.contains { $0.id == part.id } })
            )
            card.components = components
            if card.history == nil, localHistoryEnabled, let source = AgentUsageSource.forProvider(provider.id) {
                card.history = summaries[source]
            }
            found.append(card)
        }
        if found != cards { cards = found }
        hasDiscovered = true
        Log.app.info("AI providers found: \(found.map { "\($0.id)[\($0.components.map(\.id).joined(separator: "+"))]" }.joined(separator: ", "), privacy: .public)")
    }

    /// Usage state before the first refresh, from the parts that are found.
    private static func initialUsage(_ parts: [any AIAgentIntegration]) -> AIAgentUsageState {
        if parts.contains(where: { $0.usageSupport == .supported }) { return .loading }
        for part in parts {
            if case .needsConnection(let message) = part.usageSupport { return .needsConnection(message) }
        }
        let main = parts.first { $0.kind == .commandLine } ?? parts.first
        if case .notSupported(let reason)? = main?.usageSupport { return .notSupported(reason) }
        return .notSupported("Usage isn't available for this provider.")
    }

    private func updateRunning() {
        let processes = RunningProcesses.capture()
        for index in cards.indices {
            for componentIndex in cards[index].components.indices {
                let component = cards[index].components[componentIndex]
                guard let part = AIAgentRegistry.part(component.id) else { continue }
                let running = part.isRunning(component.installation, processes: processes)
                if component.running != running { cards[index].components[componentIndex].running = running }
            }
        }
    }

    // MARK: Sign-in, account and usage

    func refresh() {
        guard !cards.isEmpty else { return }
        // Never overlap: one more pass after the current one, at most.
        guard !isRefreshing else {
            refreshAgain = true
            return
        }
        isRefreshing = true
        lastRefresh = Date()
        refreshHistory()
        let snapshot = cards
        Task { @MainActor [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for card in snapshot {
                    group.addTask { @MainActor [weak self] in
                        await self?.refresh(card)
                    }
                }
            }
            guard let self else { return }
            self.isRefreshing = false
            if self.refreshAgain {
                self.refreshAgain = false
                self.refresh()
            }
        }
    }

    private func refresh(_ card: AIProviderCard) async {
        var auth = AIAgentAuth.unknown
        var account: AIAgentAccount?
        var usagePart: (any AIAgentIntegration, AIAgentInstallation)?
        var usageState: AIAgentUsageState?

        for component in card.components {
            guard let part = AIAgentRegistry.part(component.id) else { continue }
            if component.kind == .commandLine, executableChecks[component.installation.resolved.path] == nil {
                let works = await Self.runs(component.installation)
                executableChecks[component.installation.resolved.path] = works
                update(card.id) { card in
                    if let index = card.components.firstIndex(where: { $0.id == component.id }) {
                        card.components[index].executableWorks = works
                    }
                }
            }
            // Signed in if any part says so; signed out only if one says so
            // and none says signed in.
            let partAuth = await part.authStatus(component.installation)
            switch (auth, partAuth) {
            case (_, .signedIn): auth = partAuth
            case (.unknown, .signedOut): auth = .signedOut
            default: break
            }
            if account == nil { account = await part.account(component.installation) }
            switch part.usageSupport {
            case .supported:
                if usagePart == nil { usagePart = (part, component.installation) }
            case .needsConnection(let message):
                if usageState == nil { usageState = .needsConnection(message) }
            case .notSupported(let reason):
                if usageState == nil, component.kind == .commandLine { usageState = .notSupported(reason) }
            }
        }
        let finalAuth = auth
        let finalAccount = account
        let checkedAt = Date()
        update(card.id) { card in
            card.auth = finalAuth
            card.lastChecked = checkedAt
            if let finalAccount { card.account = finalAccount }
        }

        guard let (part, installation) = usagePart else {
            // Even if statusLine / telemetry isn't connected yet, show local stats
            // (e.g. Claude stats-cache.json or hook turn counts) if available.
            if let fallbackPart = card.components.compactMap({ comp in
                AIAgentRegistry.part(comp.id).map { ($0, comp.installation) }
            }).first(where: { $0.0.id == "claude-code" || $0.0.id == "gemini-cli" }),
               let localUsage = try? await fallbackPart.0.fetchUsage(fallbackPart.1) {
                update(card.id) { $0.usage = .loaded(localUsage); $0.lastChecked = Date() }
                return
            }
            if let usageState { update(card.id) { $0.usage = usageState } }
            return
        }
        if auth == .signedOut {
            update(card.id) { $0.usage = .needsSignIn }
            return
        }
        // Local sources (Claude Code's status line) work offline; network
        // queries (Codex) wait for a connection.
        if part.id == "codex", !Connectivity.shared.isOnline {
            if let logged = codexLogUsage(note: "Offline: the newest limits Codex wrote in its session log.") {
                update(card.id) { $0.usage = .loaded(logged); $0.lastChecked = Date() }
            } else {
                update(card.id) { $0.usage = .failed(APIError.offline.localizedDescription, last: $0.usage.usage) }
            }
            return
        }
        if part.id == "claude-code" {
            // Claude Code asks Anthropic for live limits; offline, it would
            // only time out.
            ClaudeLiveLimits.shared.isOnline = Connectivity.shared.isOnline
        }
        do {
            let usage = try await part.fetchUsage(installation)
            update(card.id) { $0.usage = .loaded(usage); $0.lastChecked = Date() }
            lastSuccess = max(lastSuccess ?? .distantPast, usage.asOf)
            levelChanged(card.id, usage)
            Log.app.info("AI usage: \(card.id, privacy: .public) reported \(usage.windows.count) window(s)")
        } catch AIAgentError.waiting(let message) {
            update(card.id) { $0.usage = .waiting(message); $0.lastChecked = Date() }
        } catch AIAgentError.signedOut {
            update(card.id) { $0.usage = .needsSignIn; $0.lastChecked = Date() }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? "Usage unavailable"
            if part.id == "codex", let logged = codexLogUsage(note: "Codex didn't answer (\(message)); the newest limits from its session log.") {
                update(card.id) { $0.usage = .loaded(logged); $0.lastChecked = Date() }
                return
            }
            update(card.id) { $0.usage = .failed(message, last: $0.usage.usage); $0.lastChecked = Date() }
            Log.app.info("AI usage: \(card.id, privacy: .public) failed: \(message, privacy: .public)")
        }
    }

    /// The CLI starts and answers `--version` (no account access).
    private static func runs(_ installation: AIAgentInstallation) async -> Bool {
        guard let output = await AIAuthenticationStatusService.run(installation.location, ["--version"], timeout: 10) else {
            return false
        }
        return output.status == 0
    }

    private func update(_ id: String, _ change: (inout AIProviderCard) -> Void) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        var card = cards[index]
        change(&card)
        if card != cards[index] { cards[index] = card }
    }

    /// Alerts only on a change into warning / reached, not on every refresh.
    private func levelChanged(_ id: String, _ usage: AIAgentUsage) {
        let previous = lastLevels[id]
        lastLevels[id] = usage.level
        guard usage.level != .normal, previous != usage.level,
              previous != nil || usage.level == .limitReached,
              let card = card(id) else { return }
        onLevelChange?(card, usage)
    }

    // MARK: Local token history

    /// Reads what the agents appended to their logs since the last read
    /// (off the main thread), then updates each card's history. Throttled;
    /// `force` skips the throttle (turned on, Check again).
    func refreshHistory(force: Bool = false) {
        guard localHistoryEnabled, !isReadingHistory else { return }
        if !force, let lastHistoryScan, Date().timeIntervalSince(lastHistoryScan) < Self.historyMinimumGap { return }
        isReadingHistory = true
        let store = archive
        Task { @MainActor [weak self] in
            let summaries: [AgentUsageSource: AgentUsageSummary] = await Task.detached(priority: .utility) {
                let now = Date()
                let horizon = now.addingTimeInterval(-Double(AgentUsageArchive.retentionDays) * 86_400)
                let result = store.scan([.claude, .codex, .gemini], extra: OpenCodeUsageReader.records(since: horizon), now: now)
                if !result.errors.isEmpty {
                    Log.app.info("AI usage history: \(result.errors.joined(separator: "; "), privacy: .public)")
                }
                var summaries: [AgentUsageSource: AgentUsageSummary] = [:]
                for source in AgentUsageSource.allCases {
                    summaries[source] = store.summary(source, now: now)
                }
                return summaries
            }.value
            guard let self else { return }
            self.isReadingHistory = false
            self.lastHistoryScan = Date()
            guard self.localHistoryEnabled else { return }
            self.summaries = summaries
            for index in self.cards.indices {
                let history = AgentUsageSource.forProvider(self.cards[index].id).flatMap { summaries[$0] }
                if self.cards[index].history != history { self.cards[index].history = history }
            }
        }
    }


    /// Codex's own newest limit reading from its session logs, when local
    /// history is on (reading them is part of that opt-in).
    private func codexLogUsage(note: String) -> AIAgentUsage? {
        guard localHistoryEnabled, let reading = archive.latestLimits(.codex),
              var usage = CodexAppServerClient.usage(fromLog: reading) else { return nil }
        usage.notes.append(note)
        return usage
    }

    // MARK: Provider connections

    func connect(_ providerID: String) {
        switch providerID {
        case "anthropic":
            guard ClaudeStatusLineBridge.connect() else { return }
            update("anthropic") { $0.usage = .waiting("Connected. Limits arrive with your next Claude Code reply in Terminal (Claude Code in the Claude desktop app doesn't share them).") }
            refresh()
        default:
            break
        }
    }

    func disconnect(_ providerID: String) {
        switch providerID {
        case "anthropic":
            ClaudeStatusLineBridge.disconnect()
            refresh()
        default:
            break
        }
    }

    func connectClaude() { connect("anthropic") }
    func disconnectClaude() { disconnect("anthropic") }
}
