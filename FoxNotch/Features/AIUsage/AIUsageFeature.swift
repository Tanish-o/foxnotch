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
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored var onLevelChange: ((any AIUsageProvider, AIUsageSnapshot) -> Void)?
    @ObservationIgnored private var lastLevels: [String: AIUsageSnapshot.Level] = [:]

    static let backgroundInterval: Duration = .seconds(30 * 60)
    static let staleAfter: TimeInterval = 5 * 60

    var configuredProviders: [any AIUsageProvider] {
        AIUsageProviders.all.filter { secrets.isSet(AIUsageProviders.account(for: $0)) }
    }

    func start() {
        Connectivity.shared.start()
        refresh()
        timer?.cancel()
        timer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.backgroundInterval)
                guard let self, !Task.isCancelled else { return }
                self.refresh()
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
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
    var expandedContentHeight: CGFloat {
        let rows = min(tasks.tasks.count, AIAgentTaskList.maxRows)
        return 172 + (rows == 0 ? 0 : CGFloat(rows) * (AIAgentTaskList.rowHeight + 4) + 4)
    }

    let service = AIUsageService()
    let agents = AIAgentUsageService()
    let tasks = AIAgentTaskMonitor()
    private let settings: AppSettings
    private let activities: ActivityManager
    private var isActive = false

    /// What the collapsed island shows for AI: a working agent, or the
    /// selected provider's usage.
    private enum LiveKind: Equatable { case none, usage, task }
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
    }

    /// The task shown when collapsed: the picked one while it's active,
    /// else the most recently updated active one.
    var shownTask: AIAgentTask? {
        let active = tasks.activeTasks
        if let id = selectedTaskID, let task = active.first(where: { $0.id == id }) { return task }
        return active.max { $0.updatedAt < $1.updatedAt }
    }

    func selectTask(_ id: String) {
        selectedTaskID = id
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
        agents.start()
        tasks.start()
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
        if !tasks.activeTasks.isEmpty { return .task }
        if settings.aiUsageCompact, agents.card(selectedAgentID)?.usage.usage != nil { return .usage }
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
        case .task:
            activities.setLive(LiveActivity(
                priority: ActivityPriority.aiTask,
                leadingWidth: 64,
                trailingWidth: 64,
                leading: AnyView(AIAgentTaskCompactLeading(monitor: tasks, task: { [weak self] in self?.shownTask })),
                trailing: AnyView(AIAgentTaskCompactTrailing(monitor: tasks, task: { [weak self] in self?.shownTask }))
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
        guard settings.aiTaskPopups else { return }
        let (symbol, message, tone): (String, String, ActivityTone) = switch task.phase {
        case .completed: ("checkmark.circle.fill", "Task completed successfully.", .positive)
        case .failed(let reason): ("xmark.octagon.fill", reason.map { "Task failed: \(AIAgentTaskText.readable($0))." } ?? "Task failed.", .critical)
        default: ("stop.circle.fill", "Task stopped before finishing.", .warning)
        }
        activities.flash(ActivityHighlight(
            feature: id,
            key: "task.\(task.id).\(task.turn)",
            priority: ActivityPriority.aiTaskFinished,
            symbol: symbol,
            title: task.agent.name,
            subtitle: task.summary.map { "\(message) \($0)" } ?? message,
            trailing: task.phase == .completed ? "Done" : nil,
            tone: tone,
            duration: 4
        ))
    }

    // MARK: Alerts

    private func agentLimitChanged(_ agent: AIProviderCard, _ usage: AIAgentUsage) {
        guard settings.aiUsageAlerts else { return }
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
            duration: 5
        ))
    }

    private func limitChanged(_ provider: any AIUsageProvider, _ snapshot: AIUsageSnapshot) {
        guard settings.aiUsageAlerts else { return }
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
            duration: 5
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
