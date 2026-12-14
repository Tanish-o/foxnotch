import AppKit

/// Follows AI agent tasks from their lifecycle hooks (`AgentHookBridge`).
///
/// One task per agent session, so several agents (or several sessions of
/// one agent) are tracked independently. A completion is reported once per
/// task: only on the change from working / waiting to completed, failed or
/// interrupted. Nothing is guessed: without hooks there are no tasks, and a
/// task with no news for longer than the agent's quiet limit shows "No
/// updates" instead of pretending it's still working or finished.
@MainActor
@Observable
final class AIAgentTaskMonitor {
    private(set) var tasks: [AIAgentTask] = []
    /// Hook connection per agent, refreshed when Settings or the island
    /// connects one.
    private(set) var connections: [TaskAgent: AgentHookInstaller.State] = [:]

    /// A task finished (completed, failed or interrupted).
    @ObservationIgnored var onFinish: ((AIAgentTask) -> Void)?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var sweepTask: Task<Void, Never>?

    /// Finished tasks stay listed this long.
    static let keepFinished: TimeInterval = 120
    /// Events older than this (written while FOXNOTCH wasn't running) are
    /// only used to know about sessions, never to pop up completions.
    static let replayLimit: TimeInterval = 60

    var activeTasks: [AIAgentTask] { tasks.filter { $0.phase.isActive } }

    func start() {
        refreshConnections()
        if observer == nil {
            observer = DistributedNotificationCenter.default().addObserver(
                forName: AgentHookBridge.notificationName, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.drain() }
            }
        }
        drain()
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        sweepTask?.cancel()
        sweepTask = nil
    }

    func refreshConnections() {
        var result: [TaskAgent: AgentHookInstaller.State] = [:]
        for agent in TaskAgent.allCases {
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
        tasks.removeAll { $0.agent == agent }
        refreshConnections()
    }

    // MARK: Events

    private func drain() {
        let events = AgentHookBridge.drain()
        guard !events.isEmpty else { return }
        for event in events { apply(event) }
        scheduleSweep()
    }

    private func apply(_ event: AgentHookEvent) {
        let id = "\(event.agent.rawValue).\(event.session)"
        let isLive = Date().timeIntervalSince(event.time) < Self.replayLimit
        let index = tasks.firstIndex { $0.id == id }

        switch event.kind {
        case .started:
            var task = index.map { tasks[$0] } ?? AIAgentTask(
                id: id, agent: event.agent, phase: .working, startedAt: event.time, updatedAt: event.time, turn: 0
            )
            task.summary = event.summary
            task.phase = .working
            task.startedAt = event.time
            task.updatedAt = event.time
            task.turn += 1
            upsert(task, at: index)

        case .heartbeat, .waiting:
            guard let index else {
                // Hooks connected mid-task: the task is known from here on.
                upsert(AIAgentTask(id: id, agent: event.agent, phase: event.kind == .waiting ? .waitingForInput : .working,
                                   startedAt: event.time, updatedAt: event.time, turn: 1), at: nil)
                return
            }
            tasks[index].phase = event.kind == .waiting ? .waitingForInput : .working
            tasks[index].updatedAt = event.time

        case .completed, .failed, .interrupted:
            guard let index else { return }
            let wasActive = tasks[index].phase.isActive
            tasks[index].phase = switch event.kind {
            case .completed: .completed
            case .failed: .failed(event.detail)
            default: .interrupted
            }
            tasks[index].updatedAt = event.time
            // Once per task, and only for something that just happened.
            if wasActive, isLive { onFinish?(tasks[index]) }

        case .ended:
            if let index {
                if tasks[index].phase.isActive {
                    tasks[index].phase = .interrupted
                    tasks[index].updatedAt = event.time
                    if isLive { onFinish?(tasks[index]) }
                } else {
                    tasks.remove(at: index)
                }
            }
        }
    }

    private func upsert(_ task: AIAgentTask, at index: Int?) {
        if let index { tasks[index] = task } else { tasks.append(task) }
    }

    /// Ages tasks: finished ones disappear, silent ones show "No updates".
    /// Runs only while there are tasks.
    private func scheduleSweep() {
        guard sweepTask == nil else { return }
        sweepTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.drain()
                self.sweep()
                if self.tasks.isEmpty {
                    self.sweepTask = nil
                    return
                }
            }
        }
    }

    private func sweep() {
        let now = Date()
        var changed = tasks
        changed.removeAll { task in
            !task.phase.isActive && task.phase != .noUpdates && now.timeIntervalSince(task.updatedAt) > Self.keepFinished
                || task.phase == .noUpdates && now.timeIntervalSince(task.updatedAt) > task.agent.quietLimit * 2
        }
        for index in changed.indices where changed[index].phase.isActive
            && now.timeIntervalSince(changed[index].updatedAt) > changed[index].agent.quietLimit {
            changed[index].phase = .noUpdates
        }
        if changed != tasks { tasks = changed }
    }
}
