import AppKit

/// Follows AI agent tasks from two sources:
/// - their lifecycle hooks (`AgentHookBridge`, once connected in Settings),
/// - their own session records on this Mac (`AgentTaskLogWatcher`: Claude
///   Code, Codex, Cursor, OpenCode), when log monitoring is on.
///
/// One task per agent session, so several agents (or several sessions of
/// one agent) are tracked independently. Once a session's hooks report,
/// they decide its state and the logs only add details (folder, model,
/// last tool). A completion is reported once per task: only on the change
/// from working / waiting to completed, failed or interrupted. Nothing is
/// guessed: a process that disappears is not a completion, and a task with
/// no news for longer than the agent's quiet limit shows "No updates".
@MainActor
@Observable
final class AIAgentTaskMonitor {
    private(set) var tasks: [AIAgentTask] = []
    /// Hook connection per agent, refreshed when Settings or the island
    /// connects one.
    private(set) var connections: [TaskAgent: AgentHookInstaller.State] = [:]
    /// Finished tasks, newest first (kept on disk, at most `historyLimit`).
    private(set) var history: [AIAgentTaskRecord] = []
    /// The task that just finished, for the collapsed island's brief
    /// completion state. Cleared after `finishedLinger`.
    private(set) var justFinished: AIAgentTask?

    /// A task finished (completed, failed or interrupted).
    @ObservationIgnored var onFinish: ((AIAgentTask) -> Void)?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var sweepScheduled = false
    @ObservationIgnored private var followsEnergy = false
    private static let sweepKey = "ai-tasks.sweep"
    @ObservationIgnored private var lingerTask: Task<Void, Never>?
    @ObservationIgnored private var logWatcher: AgentTaskLogWatcher?

    /// Finished tasks stay listed this long.
    static let keepFinished: TimeInterval = 120
    /// The collapsed island shows a finished task this long.
    static let finishedLinger: TimeInterval = 8
    /// Events older than this (written while FOXNOTCH wasn't running) are
    /// only used to know about sessions, never to pop up completions.
    static let replayLimit: TimeInterval = 60
    static let historyLimit = 20

    var activeTasks: [AIAgentTask] { tasks.filter { $0.phase.isActive } }

    func start(logMonitoring: Bool, summaries: Bool) {
        refreshConnections()
        if history.isEmpty { history = Self.loadHistory() }
        if observer == nil {
            observer = DistributedNotificationCenter.default().addObserver(
                forName: AgentHookBridge.notificationName, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.drain() }
            }
        }
        drain()
        setLogMonitoring(logMonitoring, summaries: summaries)
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        CoarseClock.shared.cancel(Self.sweepKey)
        sweepScheduled = false
        logWatcher?.stop()
        logWatcher = nil
    }

    /// Turns reading the agents' session logs on or off. Off: tasks known
    /// only from logs are dropped (their state can't be followed any more).
    func setLogMonitoring(_ on: Bool, summaries: Bool) {
        if on {
            guard logWatcher == nil else { logWatcher?.setSummaries(summaries); return }
            let watcher = AgentTaskLogWatcher { [weak self] events in
                MainActor.assumeIsolated { self?.receive(events) }
            }
            logWatcher = watcher
            watcher.setPollScale(EnergyMonitor.shared.intervalScale)
            watcher.start(summaries: summaries)
            if !followsEnergy {
                followsEnergy = true
                observeChanges({ EnergyMonitor.shared.intervalScale }) { [weak self] scale in
                    self?.logWatcher?.setPollScale(scale)
                }
            }
        } else {
            logWatcher?.stop()
            logWatcher = nil
            tasks.removeAll { !$0.viaHooks }
        }
    }

    func refreshConnections() {
        var result: [TaskAgent: AgentHookInstaller.State] = [:]
        for agent in TaskAgent.hookable {
            let installed = AIAgentRegistry.providers.first { $0.id == agent.providerID }?
                .parts.contains { $0.kind == .commandLine && $0.locate() != nil } ?? false
            result[agent] = AgentHookInstaller.state(agent, installed: installed)
        }
        if result != connections { connections = result }
    }

    func connect(_ agent: TaskAgent) {
        AgentHookInstaller.connect(agent)
        refreshConnections()
    }

    func disconnect(_ agent: TaskAgent) {
        AgentHookInstaller.disconnect(agent)
        tasks.removeAll { $0.agent == agent && $0.viaHooks }
        refreshConnections()
    }

    func clearHistory() {
        history = []
        Self.saveHistory([])
    }

    // MARK: Events

    private func drain() {
        receive(AgentHookBridge.drain())
    }

    private func receive(_ events: [AgentHookEvent]) {
        guard !events.isEmpty else { return }
        for event in events { apply(event) }
        scheduleSweep()
    }

    func apply(_ event: AgentHookEvent) {
        let id = "\(event.agent.rawValue).\(event.session)"
        let isLive = Date().timeIntervalSince(event.time) < Self.replayLimit
        let fromLog = event.fromLog == true
        let index = tasks.firstIndex { $0.id == id }

        // A session its hooks report on: the logs only add details.
        if fromLog, let index, tasks[index].viaHooks {
            merge(event, into: index)
            return
        }

        switch event.kind {
        case .started:
            if let index, tasks[index].phase.isActive, abs(event.time.timeIntervalSince(tasks[index].startedAt)) < 30 || fromLog {
                // The same task seen from the other source, or again.
                if !fromLog { tasks[index].viaHooks = true }
                if let summary = event.summary { tasks[index].summary = summary }
                merge(event, into: index)
                return
            }
            var task = index.map { tasks[$0] } ?? AIAgentTask(
                id: id, agent: event.agent, phase: .working, startedAt: event.time, updatedAt: event.time, turn: 0
            )
            task.summary = event.summary
            task.phase = .working
            task.startedAt = event.time
            task.updatedAt = event.time
            task.endedAt = nil
            task.activity = nil
            task.turn += 1
            if !fromLog { task.viaHooks = true }
            upsert(task, at: index)
            merge(event, into: tasks.firstIndex { $0.id == id })

        case .heartbeat, .waiting:
            guard let index else {
                // Followed from here on (hooks connected mid-task, or a log
                // written by a task that was already running).
                var task = AIAgentTask(id: id, agent: event.agent, phase: event.kind == .waiting ? .waitingForInput : .working,
                                       startedAt: event.time, updatedAt: event.time, turn: 1)
                task.viaHooks = !fromLog
                upsert(task, at: nil)
                merge(event, into: tasks.firstIndex { $0.id == id })
                return
            }
            if !fromLog { tasks[index].viaHooks = true }
            // Work going on after "No updates", or after the user answered.
            if tasks[index].phase.isActive || tasks[index].phase == .noUpdates {
                tasks[index].phase = event.kind == .waiting ? .waitingForInput : .working
            }
            tasks[index].updatedAt = event.time
            merge(event, into: index)

        case .completed, .failed, .interrupted:
            guard let index else { return }
            if !fromLog { tasks[index].viaHooks = true }
            finish(index, as: event.kind, detail: event.detail, at: event.time, isLive: isLive)
            merge(event, into: index)

        case .ended:
            if let index {
                if tasks[index].phase.isActive {
                    // The session closed in the middle of a task.
                    finish(index, as: .interrupted, detail: nil, at: event.time, isLive: isLive)
                } else {
                    tasks.remove(at: index)
                }
            }
        }
    }

    /// Details any source can add, without touching the state.
    private func merge(_ event: AgentHookEvent, into index: Int?) {
        guard let index else { return }
        if let project = event.project { tasks[index].project = project }
        if let model = event.model { tasks[index].model = model }
        if let activity = event.activity, tasks[index].phase.isActive { tasks[index].activity = activity }
        if tasks[index].phase.isActive {
            tasks[index].lastActivityAt = max(tasks[index].lastActivityAt ?? event.time, event.time)
        }
    }

    private func finish(_ index: Int, as kind: AgentHookEvent.Kind, detail: String?, at time: Date, isLive: Bool) {
        let wasActive = tasks[index].phase.isActive || tasks[index].phase == .noUpdates
        guard wasActive else { return }
        tasks[index].phase = switch kind {
        case .completed: .completed
        case .failed: .failed(detail)
        default: .interrupted
        }
        tasks[index].updatedAt = time
        tasks[index].endedAt = time
        tasks[index].activity = nil
        let task = tasks[index]
        record(task, endedAt: time)
        // Once per task, and only for something that just happened.
        guard isLive else { return }
        justFinished = task
        lingerTask?.cancel()
        lingerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.finishedLinger))
            guard let self, !Task.isCancelled else { return }
            self.justFinished = nil
        }
        onFinish?(task)
    }

    private func upsert(_ task: AIAgentTask, at index: Int?) {
        if let index { tasks[index] = task } else { tasks.append(task) }
    }

    // MARK: Ageing

    /// Ages tasks: finished ones disappear, silent ones show "No updates",
    /// a Claude Code session whose process is gone stops. Runs only while
    /// there are tasks, on the shared background clock.
    private func scheduleSweep() {
        guard !sweepScheduled else { return }
        sweepScheduled = true
        CoarseClock.shared.schedule(Self.sweepKey, every: 30) { [weak self] in
            guard let self else { return }
            self.drain()
            self.sweep()
            self.checkClaudeProcesses()
            if self.tasks.isEmpty {
                CoarseClock.shared.cancel(Self.sweepKey)
                self.sweepScheduled = false
            }
        }
    }

    private func sweep() {
        let now = Date()
        var changed = tasks
        changed.removeAll { task in
            task.phase.isFinished && now.timeIntervalSince(task.updatedAt) > Self.keepFinished
                || task.phase == .noUpdates && now.timeIntervalSince(task.updatedAt) > task.agent.quietLimit * 2
        }
        for index in changed.indices where changed[index].phase.isActive
            && now.timeIntervalSince(max(changed[index].updatedAt, changed[index].lastActivityAt ?? .distantPast)) > changed[index].agent.quietLimit {
            changed[index].phase = .noUpdates
        }
        if changed != tasks { tasks = changed }
    }

    /// Claude Code lists running sessions with their process; a working
    /// task whose listed process is gone ended without finishing.
    private func checkClaudeProcesses() {
        let candidates = tasks.filter { $0.agent == .claude && $0.phase.isActive && !$0.viaHooks }
        guard !candidates.isEmpty else { return }
        Task { @MainActor [weak self] in
            // Reading a few small files: off the main thread.
            let ended = await Task.detached(priority: .utility) { ClaudeSessionRegistry.endedSessions() }.value
            guard let self, !ended.isEmpty else { return }
            for task in self.tasks where task.agent == .claude && task.phase.isActive && !task.viaHooks {
                let session = String(task.id.dropFirst(TaskAgent.claude.rawValue.count + 1))
                if ended.contains(session) {
                    self.apply(AgentHookEvent(agent: .claude, session: session, kind: .ended, summary: nil, detail: nil,
                                              time: Date(), fromLog: true))
                }
            }
        }
    }

    // MARK: History

    private func record(_ task: AIAgentTask, endedAt: Date) {
        guard let entry = AIAgentTaskRecord(task, endedAt: endedAt), !history.contains(where: { $0.id == entry.id }) else { return }
        history.insert(entry, at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        Self.saveHistory(history)
    }

    private static var historyURL: URL {
        AppIdentity.supportDirectory.appending(path: "agent-task-history.json")
    }

    private static func loadHistory() -> [AIAgentTaskRecord] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([AIAgentTaskRecord].self, from: data)) ?? []
    }

    private static func saveHistory(_ history: [AIAgentTaskRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(history) else { return }
        let url = historyURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) == false {
            Log.app.error("AI tasks: couldn't save the task history")
        }
    }
}
