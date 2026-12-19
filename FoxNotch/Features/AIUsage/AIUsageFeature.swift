import SwiftUI

extension FeatureID {
    static let aiUsage = FeatureID("aiUsage")
}

/// One provider's state in the island.
enum AIUsageState: Equatable {
    case loading
    case loaded(AIUsageSnapshot)
    case failed(String, last: AIUsageSnapshot?)
}

/// Fetches usage from the providers the user added a key for. Refreshes
/// when the tab opens (if older than 5 minutes) and every 30 minutes while
/// the feature is on, so limit warnings can appear. Pauses while offline.
@MainActor
@Observable
final class AIUsageService {
    private(set) var states: [String: AIUsageState] = [:]
    private(set) var lastRefresh: Date?

    @ObservationIgnored private let secrets = SecretStore.shared
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored var onLevelChange: ((any AIUsageProvider, AIUsageSnapshot) -> Void)?
    @ObservationIgnored private var lastLevels: [String: AIUsageSnapshot.Level] = [:]

    static let backgroundInterval: TimeInterval = 30 * 60
    static let staleAfter: TimeInterval = 5 * 60
    private static let clockKey = "ai-usage.api-providers"

    var configuredProviders: [any AIUsageProvider] {
        AIUsageProviders.all.filter { secrets.isSet(AIUsageProviders.account(for: $0)) }
    }

    func start() {
        Connectivity.shared.start()
        refresh()
        // On the shared background clock (one timer for all slow checks).
        CoarseClock.shared.schedule(Self.clockKey, every: Self.backgroundInterval) { [weak self] in
            self?.refresh()
        }
    }

    func stop() {
        CoarseClock.shared.cancel(Self.clockKey)
    }

    func refreshIfStale() {
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < Self.staleAfter { return }
        refresh()
    }

    /// Keys changed in Settings: drop providers without a key, fetch new ones.
    func keysChanged() {
        let ids = Set(configuredProviders.map(\.id))
        states = states.filter { ids.contains($0.key) }
        lastLevels = lastLevels.filter { ids.contains($0.key) }
        refresh()
    }

    func refresh() {
        guard !inFlight else { return }
        let providers = configuredProviders
        guard !providers.isEmpty else {
            states = [:]
            return
        }
        guard Connectivity.shared.isOnline else {
            for provider in providers {
                states[provider.id] = .failed(APIError.offline.localizedDescription, last: snapshot(provider.id))
            }
            return
        }
        inFlight = true
        lastRefresh = Date()
        for provider in providers where snapshot(provider.id) == nil {
            states[provider.id] = .loading
        }
        Task { @MainActor [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for provider in providers {
                    guard let key = self?.secrets.value(for: AIUsageProviders.account(for: provider)) else { continue }
                    group.addTask { @MainActor [weak self] in
                        do {
                            let result = try await provider.fetch(key: key)
                            self?.apply(result, for: provider)
                        } catch {
                            self?.fail(error, for: provider)
                        }
                    }
                }
            }
            self?.inFlight = false
        }
    }

    func snapshot(_ id: String) -> AIUsageSnapshot? {
        switch states[id] {
        case .loaded(let snapshot): snapshot
        case .failed(_, let last): last
        default: nil
        }
    }

    private func apply(_ snapshot: AIUsageSnapshot, for provider: any AIUsageProvider) {
        states[provider.id] = .loaded(snapshot)
        let previous = lastLevels[provider.id]
        lastLevels[provider.id] = snapshot.level
        // Alert only on a change into warning / reached, not on every refresh.
        if snapshot.level != .normal, previous != snapshot.level, previous != nil || snapshot.level == .limitReached {
            onLevelChange?(provider, snapshot)
        }
    }

    private func fail(_ error: Error, for provider: any AIUsageProvider) {
        let message = (error as? LocalizedError)?.errorDescription ?? "Request failed"
        states[provider.id] = .failed(message, last: snapshot(provider.id))
    }
}

/// AI usage: the AI agents installed on this Mac (found automatically, no
/// keys needed) with the usage each one reports through its own supported
/// interface, plus optional API-key providers (OpenAI, Anthropic,
/// OpenRouter). Agents that don't report usage are listed as such; nothing
/// is estimated.
@MainActor
final class AIUsageFeature: IslandFeature {
    let id = FeatureID.aiUsage
    let title = "AI Agents"
    let symbolName = "sparkles"
    let summary = "AI agents on this Mac: what they're working on (via their hooks, once connected) and the usage each reports, plus optional API-key providers."

    /// Provider cards, plus a row per running or recent agent task.
    /// One or two rows of compact tiles; taller while a provider is open
    /// (more with token history, so its details fit).
    var expandedContentHeight: CGFloat {
        let history: CGFloat = agents.cards.contains { $0.history != nil } ? 56 : 0
        let panel: CGFloat = tasks.tasks.isEmpty ? 0 : AIAgentTaskPanel.height(taskCount: tasks.tasks.count) + 6
        let count = agents.cards.count + service.configuredProviders.count
        return AIProviderGrid<EmptyView, EmptyView>.height(count: count, expanded: agents.expandedCardID != nil, history: history) + panel
    }

    let service = AIUsageService()
    let agents = AIAgentUsageService()
    let tasks = AIAgentTaskMonitor()
    private let settings: AppSettings
    private let activities: ActivityManager
    private var isActive = false

    /// What the collapsed island shows for AI: a working (or just
    /// finished) agent task, or the selected provider's usage. The task's
    /// id and state are part of it, so the Smart Activity Stack's card is
    /// updated when they change.
    private enum LiveKind: Equatable {
        case none, usage
        case task(id: String, phase: AIAgentTaskPhase, others: Int)
    }
    private var liveShown = LiveKind.none
    /// The task picked in the island (in memory; tasks are short-lived).
    private(set) var selectedTaskID: String?

    init(settings: AppSettings, activities: ActivityManager) {
        self.settings = settings
        self.activities = activities
        observeChanges({ SecretStore.shared.configured }) { [weak self] _ in
            guard let self, self.isActive else { return }
            self.service.keysChanged()
        }
        observeChanges({ [weak self] in self?.wantsLive ?? .none }) { [weak self] _ in
            self?.updateLive()
        }
        observeChanges({ [weak self] in self?.settings.aiLocalUsageHistory ?? false }) { [weak self] enabled in
            guard let self, self.isActive else { return }
            self.agents.localHistoryEnabled = enabled
        }
        observeChanges({ [weak self] in self?.settings.aiClaudeLiveLimits ?? true }) { [weak self] _ in
            guard let self, self.isActive else { return }
            ClaudeLiveLimits.shared.retrySoon()
            self.agents.refresh()
        }
        observeChanges({ [weak self] in
            [self?.settings.aiTaskLogMonitoring ?? true, self?.settings.aiTaskSummaries ?? true]
        }) { [weak self] values in
            guard let self, self.isActive else { return }
            self.tasks.setLogMonitoring(values[0], summaries: values[1])
        }
    }

    /// The task shown when collapsed and at the top of the expanded panel:
    /// the picked one while it's active, else the most recently updated
    /// active one, else (briefly) the one that just finished.
    var shownTask: AIAgentTask? {
        let active = tasks.activeTasks
        if let id = selectedTaskID, let task = active.first(where: { $0.id == id }) { return task }
        if let task = active.max(by: { $0.updatedAt < $1.updatedAt }) { return task }
        if let finished = tasks.justFinished {
            return tasks.tasks.first { $0.id == finished.id } ?? finished
        }
        return nil
    }

    /// The task the expanded panel shows: the shown one, or the picked one
    /// even after it finished, or the most recent.
    var panelTask: AIAgentTask? {
        if let id = selectedTaskID, let task = tasks.tasks.first(where: { $0.id == id }) { return task }
        return shownTask ?? tasks.tasks.max { $0.updatedAt < $1.updatedAt }
    }

    func selectTask(_ id: String) {
        selectedTaskID = id
        updateLive()
    }

    /// The selected provider card, or the first one that reports usage.
    var selectedAgentID: String? {
        if let id = settings.aiSelectedAgent, agents.card(id) != nil { return id }
        return agents.cards.first { $0.usage.usage != nil }?.id
            ?? agents.cards.first { if case .notSupported = $0.usage { false } else { true } }?.id
            ?? agents.cards.first?.id
    }

    func select(_ agentID: String) {
        settings.aiSelectedAgent = agentID
    }

    func activate(host: IslandHost) {
        isActive = true
        service.onLevelChange = { [weak self] provider, snapshot in
            self?.limitChanged(provider, snapshot)
        }
        agents.onLevelChange = { [weak self] agent, usage in
            self?.agentLimitChanged(agent, usage)
        }
        tasks.onFinish = { [weak self] task in
            self?.taskFinished(task)
        }
        service.start()
        agents.localHistoryEnabled = settings.aiLocalUsageHistory
        agents.start()
        tasks.start(logMonitoring: settings.aiTaskLogMonitoring, summaries: settings.aiTaskSummaries)
        updateLive()
    }

    func deactivate() {
        isActive = false
        service.stop()
        agents.stop()
        tasks.stop()
        updateLive()
    }

    func didBecomeVisible() {
        // Opening AI Agents always starts on the overview of every provider.
        agents.expandedCardID = nil
        service.refreshIfStale()
        agents.sectionOpened()
        tasks.refreshConnections()
    }

    func makeExpandedView() -> AnyView {
        AnyView(AIUsageExpandedView(service: service, agents: agents, feature: self))
    }

    // MARK: Collapsed island

    /// A working agent first; otherwise the selected provider's usage, if
    /// it reports usage and the user wants it around the notch.
    private var wantsLive: LiveKind {
        guard isActive else { return .none }
        if let task = shownTask {
            return .task(id: task.id, phase: task.phase, others: max(0, tasks.activeTasks.count - (task.phase.isActive ? 1 : 0)))
        }
        if settings.aiUsageCompact, let card = agents.card(selectedAgentID),
           card.usage.usage != nil || (card.history?.today.tokens.total ?? 0) > 0 { return .usage }
        return .none
    }

    private func updateLive() {
        let kind = wantsLive
        guard kind != liveShown else { return }
        liveShown = kind
        switch kind {
        case .none:
            activities.setLive(nil, for: id)
        case .usage:
            activities.setLive(LiveActivity(
                priority: ActivityPriority.aiUsage,
                leadingWidth: 44,
                trailingWidth: 44,
                leading: AnyView(AIAgentCompactLeading(service: agents, selectedID: { [weak self] in self?.selectedAgentID })),
                trailing: AnyView(AIAgentCompactTrailing(service: agents, selectedID: { [weak self] in self?.selectedAgentID }))
            ), for: id)
        case .task(_, let phase, let others):
            // Same size and place as music's artwork and visualizer.
            let task = shownTask
            let state: ActivityState = switch phase {
            case .working: .active
            case .waitingForInput: .alert
            case .noUpdates: .paused
            default: .completed
            }
            let subtitle = task.map { task in
                [task.agent.name, AIAgentTaskText.status(task.phase), task.project, others > 0 ? "+\(others) more" : nil]
                    .compactMap { $0 }.joined(separator: " · ")
            }
            activities.setLive(LiveActivity(
                priority: ActivityPriority.aiTask,
                leadingWidth: 44,
                trailingWidth: 44,
                leading: AnyView(AIAgentTaskCompactLeading(monitor: tasks, task: { [weak self] in self?.shownTask })),
                trailing: AnyView(AIAgentTaskCompactTrailing(monitor: tasks, task: { [weak self] in self?.shownTask })),
                indicator: .aiTasks,
                category: .interactive,
                state: state,
                subtitle: subtitle,
                isDismissible: !phase.isActive,
                expiresAt: phase.isFinished ? Date().addingTimeInterval(AIAgentTaskMonitor.finishedLinger) : nil
            ), for: id)
        }
    }

    // MARK: Task completion

    /// A short popup when an agent's task ends: success, failure or
    /// interruption, once per task (the monitor guarantees that). Each
    /// task has its own key, so two agents finishing together queue up
    /// instead of replacing each other; music and other activities come
    /// back afterwards.
    private func taskFinished(_ task: AIAgentTask) {
        // Whether it shows is decided by Settings › Notifications › AI agent
        // tasks (`aiTaskPopups`); a failure is critical and always shows.
        var failed = false
        if case .failed = task.phase { failed = true }
        let (symbol, message, tone): (String, String, ActivityTone) = switch task.phase {
        case .completed: ("checkmark.circle.fill", "Task completed successfully.", .positive)
        case .failed(let reason): ("xmark.octagon.fill", reason.map { "Task failed: \(AIAgentTaskText.readable($0))." } ?? "Task failed.", .critical)
        default: ("stop.circle.fill", "Task stopped before finishing.", .warning)
        }
        if settings.aiTaskSystemNotifications {
            AgentTaskNotifier.post(task)
        }
        activities.flash(ActivityHighlight(
            feature: id,
            key: "task.\(task.id).\(task.turn)",
            priority: ActivityPriority.aiTaskFinished,
            symbol: symbol,
            title: [task.agent.name, task.project].compactMap { $0 }.joined(separator: " · "),
            subtitle: task.summary.map { "\(message) \($0)" } ?? message,
            trailing: AIAgentTaskText.duration(task.elapsed()),
            tone: tone,
            duration: 4,
            notice: .aiTasks,
            isCritical: failed
        ))
    }

    // MARK: Alerts

    private func agentLimitChanged(_ agent: AIProviderCard, _ usage: AIAgentUsage) {
        // Settings › Notifications › AI usage limits decides whether it shows.
        let reached = usage.level == .limitReached
        let window = usage.mainWindow
        activities.flash(ActivityHighlight(
            feature: id,
            key: "agent.\(agent.id)",
            priority: ActivityPriority.aiUsageWarning,
            symbol: reached ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill",
            title: reached ? "\(agent.name) limit reached" : "\(agent.name) limit almost reached",
            subtitle: window?.resetsAt.map { AIAgentFormat.reset($0).capitalizingFirst } ?? "As reported by \(agent.name)",
            trailing: window.map { "\(Int($0.remainingPercent.rounded()))% left" },
            tone: reached ? .critical : .warning,
            duration: 5,
            notice: .aiLimits
        ))
    }

    private func limitChanged(_ provider: any AIUsageProvider, _ snapshot: AIUsageSnapshot) {
        let reached = snapshot.level == .limitReached
        activities.flash(ActivityHighlight(
            feature: id,
            key: "ai.\(provider.id)",
            priority: ActivityPriority.aiUsageWarning,
            symbol: reached ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill",
            title: reached ? "\(provider.name) limit reached" : "\(provider.name) limit almost reached",
            subtitle: snapshot.resetDescription ?? "As reported by \(provider.name)",
            trailing: snapshot.remainingUSD.map { AIUsageFormat.usd($0) + " left" },
            tone: reached ? .critical : .warning,
            duration: 5,
            notice: .aiLimits
        ))
    }
}

enum AIUsageFormat {
    static func usd(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value < 100 ? 2 : 0)))
    }

    static func tokens(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName)) + " tokens"
    }
}

private extension String {
    var capitalizingFirst: String { prefix(1).uppercased() + dropFirst() }
}
