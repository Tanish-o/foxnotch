import SwiftUI

// MARK: - Text

enum AIAgentTaskText {
    static func status(_ phase: AIAgentTaskPhase) -> String {
        switch phase {
        case .working: "Working"
        case .waitingForInput: "Needs you"
        case .completed: "Done"
        case .failed: "Failed"
        case .interrupted: "Stopped"
        case .noUpdates: "No updates"
        }
    }

    static func detail(_ task: AIAgentTask) -> String {
        switch task.phase {
        case .working: task.summary ?? task.agent.workingText
        case .waitingForInput: task.summary.map { "Waiting for you · \($0)" } ?? "Waiting for your input"
        case .noUpdates: "No word from \(task.agent.name) for a while"
        case .failed(let reason): reason.map(readable).map { "Failed: \($0)" } ?? (task.summary ?? "Task failed")
        case .interrupted: task.summary ?? "Stopped before finishing"
        case .completed: task.summary ?? "Task completed"
        }
    }

    static func tint(_ phase: AIAgentTaskPhase, accent: Color) -> Color {
        switch phase {
        case .working: accent
        case .waitingForInput, .interrupted: ActivityTone.warning.color
        case .completed: ActivityTone.positive.color
        case .failed: ActivityTone.critical.color
        case .noUpdates: Theme.tertiaryText
        }
    }

    /// "rate_limit" → "rate limit".
    static func readable(_ reason: String) -> String {
        reason.replacingOccurrences(of: "_", with: " ")
    }

    /// 45s, 4m 12s, 1h 5m.
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m \(total % 60)s" }
        return "\(total / 3600)h \(total % 3600 / 60)m"
    }

    /// "claude-opus-5-5" → "opus-5-5"; "gpt-5.5-codex" stays.
    static func model(_ model: String) -> String {
        var name = model
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        if name.hasPrefix("claude-") { name = String(name.dropFirst(7)) }
        if let bracket = name.firstIndex(of: "[") { name = String(name[..<bracket]) }
        return name
    }

    static func symbol(_ agent: TaskAgent) -> String {
        switch agent {
        case .claude: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .gemini: "sparkle"
        case .opencode: "curlybraces"
        case .cursor: "cursorarrow.rays"
        }
    }
}

// MARK: - Shared pieces

/// The agent's mark: its symbol on a tinted rounded square, the size of
/// music's artwork in the collapsed island.
struct AIAgentMark: View {
    let agent: TaskAgent
    var size: CGFloat = 22

    var body: some View {
        let accent = AIProviderStyle.accent(agent.providerID)
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(accent.opacity(0.18))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(accent.opacity(0.45), lineWidth: 0.75)
            )
            .overlay(
                Image(systemName: AIAgentTaskText.symbol(agent))
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(accent)
            )
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The working indicator: three purple dots in a travelling wave with a
/// soft glow, like music's visualizer in size and cost (one `Canvas`, at
/// most 30 redraws a second, stopped when nothing moves). Waiting, done,
/// failed and stopped are symbols; done and failed arrive with a short
/// bounce and a glow that fades.
struct AIAgentWorkingIndicator: View {
    let phase: AIAgentTaskPhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false

    var body: some View {
        Group {
            switch phase {
            case .working:
                let energy = EnergyMonitor.shared
                TimelineView(.animation(minimumInterval: 1.0 / energy.frameRate(30),
                                        paused: reduceMotion || !energy.animationsRunning)) { context in
                    AIWorkingDots(time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
                }
                .shadow(color: Theme.purple.opacity(0.55), radius: 4)
            case .waitingForInput:
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ActivityTone.warning.color)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && EnergyMonitor.shared.animationsRunning)
            case .completed, .failed, .interrupted:
                let (symbol, tint): (String, Color) = switch phase {
                case .completed: ("checkmark.circle.fill", ActivityTone.positive.color)
                case .failed: ("xmark.octagon.fill", ActivityTone.critical.color)
                default: ("stop.circle.fill", ActivityTone.warning.color)
                }
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, options: .nonRepeating, value: glow)
                    .background(
                        Circle()
                            .fill(phase == .completed ? Theme.purple : tint)
                            .blur(radius: 6)
                            .opacity(glow ? 0.0 : 0.75)
                            .scaleEffect(glow ? 1.8 : 0.8)
                    )
                    .onAppear {
                        guard !reduceMotion else { glow = true; return }
                        withAnimation(.easeOut(duration: 1.2)) { glow = true }
                    }
            case .noUpdates:
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct AIWorkingDots: View {
    let time: TimeInterval
    private static let gradient = Gradient(colors: [Theme.purpleLight, Theme.purple, Theme.purpleDeep])

    var body: some View {
        Canvas { gc, size in
            let count = 3
            let dot = min(size.height * 0.36, 4.6)
            let spacing = (size.width - CGFloat(count) * dot) / CGFloat(count + 1)
            let shading = GraphicsContext.Shading.linearGradient(
                Self.gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
            )
            for index in 0..<count {
                // A wave that passes left to right every 1.2 seconds.
                let phase = (time / 1.2 - Double(index) * 0.18).truncatingRemainder(dividingBy: 1)
                let lift = max(0, sin(phase * 2 * .pi))
                let scale = 0.7 + 0.45 * lift
                let side = dot * CGFloat(scale)
                let x = spacing + CGFloat(index) * (dot + spacing) + (dot - side) / 2
                let y = (size.height - side) / 2 - CGFloat(lift) * size.height * 0.18
                var layer = gc
                layer.opacity = 0.55 + 0.45 * lift
                layer.fill(Path(ellipseIn: CGRect(x: x, y: y, width: side, height: side)), with: shading)
            }
        }
    }
}

// MARK: - Collapsed island

/// Left of the notch while an agent works: its mark, where music shows
/// the artwork.
struct AIAgentTaskCompactLeading: View {
    let monitor: AIAgentTaskMonitor
    let task: () -> AIAgentTask?

    var body: some View {
        HStack(spacing: 0) {
            if let task = task() {
                AIAgentMark(agent: task.agent, size: 22)
                    .help("\(task.agent.name): \(AIAgentTaskText.status(task.phase))")
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        guard let task = task() else { return "" }
        let others = monitor.activeTasks.count - (task.phase.isActive ? 1 : 0)
        return "\(task.agent.name): \(AIAgentTaskText.status(task.phase))" + (others > 0 ? ", \(others) more agents working" : "")
    }
}

/// Right of the notch: the working indicator, where music shows its
/// visualizer; a check, cross or stop sign for a few seconds after the
/// task ends.
struct AIAgentTaskCompactTrailing: View {
    let monitor: AIAgentTaskMonitor
    let task: () -> AIAgentTask?

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            if let task = task() {
                AIAgentWorkingIndicator(phase: task.phase)
                    .frame(width: 24, height: 14)
                    .id("\(task.id).\(task.turn).\(AIAgentTaskText.status(task.phase))")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.trailing, 10)
        .animation(.smooth(duration: 0.3), value: task().map { "\($0.id)\(AIAgentTaskText.status($0.phase))" })
        .accessibilityHidden(true)
    }
}

// MARK: - Expanded island

/// The task panel at the top of AI Agents: the shown agent's task in
/// detail, a switcher when several agents have tasks, and the last
/// finished task. Only real details: an agent that doesn't report one
/// leaves it out.
struct AIAgentTaskPanel: View {
    let monitor: AIAgentTaskMonitor
    let task: AIAgentTask?
    let select: (String) -> Void

    static let cardHeight: CGFloat = 74
    static let switcherHeight: CGFloat = 22
    static let historyHeight: CGFloat = 14

    static func height(taskCount: Int) -> CGFloat {
        cardHeight + (taskCount > 1 ? switcherHeight + 6 : 0) + historyHeight + 4
    }

    var body: some View {
        let tasks = monitor.tasks.sorted(by: Self.order)
        VStack(alignment: .leading, spacing: 6) {
            if tasks.count > 1 {
                AIAgentTaskSwitcher(tasks: tasks, selectedID: task?.id, select: select)
                    .frame(height: Self.switcherHeight)
            }
            if let task {
                AIAgentTaskCard(task: task)
                    .frame(height: Self.cardHeight)
                    .id(task.id)
                    .transition(.opacity)
            }
            AIAgentTaskHistoryLine(history: monitor.history, excluding: task)
                .frame(height: Self.historyHeight)
        }
        .animation(.smooth(duration: 0.3), value: task?.id)
    }

    /// Active first, then most recent.
    static func order(_ a: AIAgentTask, _ b: AIAgentTask) -> Bool {
        if a.phase.isActive != b.phase.isActive { return a.phase.isActive }
        return a.updatedAt > b.updatedAt
    }
}

private struct AIAgentTaskSwitcher: View {
    let tasks: [AIAgentTask]
    let selectedID: String?
    let select: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(tasks) { task in
                    let selected = task.id == selectedID
                    let tint = AIAgentTaskText.tint(task.phase, accent: AIProviderStyle.accent(task.agent.providerID))
                    Button { select(task.id) } label: {
                        HStack(spacing: 5) {
                            AIAgentMark(agent: task.agent, size: 14)
                            Text(task.project.map { "\(task.agent.shortName) · \($0)" } ?? task.agent.shortName)
                                .font(.system(size: 10, weight: .semibold))
                                .lineLimit(1)
                            Circle().fill(tint).frame(width: 5, height: 5)
                        }
                        .foregroundStyle(selected ? Theme.primaryText : Theme.secondaryText)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(Capsule().fill(Theme.wash(selected ? 0.11 : 0.05)))
                        .overlay(Capsule().strokeBorder(Theme.purple.opacity(selected ? 0.5 : 0), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(task.agent.name), \(AIAgentTaskText.status(task.phase))")
                }
            }
        }
    }
}

private struct AIAgentTaskCard: View {
    let task: AIAgentTask

    private struct Detail: Identifiable {
        let symbol: String
        let text: String
        var id: String { symbol }
    }

    var body: some View {
        let accent = AIProviderStyle.accent(task.agent.providerID)
        let tint = AIAgentTaskText.tint(task.phase, accent: accent)
        HStack(alignment: .top, spacing: 10) {
            AIAgentMark(agent: task.agent, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(task.agent.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if task.phase.isActive {
                            AIAgentWorkingIndicator(phase: task.phase).frame(width: 16, height: 9)
                        }
                        Text(AIAgentTaskText.status(task.phase))
                    }
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(tint.opacity(0.14)))
                    Spacer(minLength: 4)
                    elapsed
                }
                Text(AIAgentTaskText.detail(task))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                details
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(Theme.wash(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(task.phase.isActive ? Theme.purple.opacity(0.35) : Theme.hairline, lineWidth: 0.75)
        )
        .shadow(color: task.phase.isActive ? Theme.purple.opacity(0.18) : .clear, radius: 8)
        .accessibilityElement(children: .combine)
    }

    /// Elapsed time, ticking once a second while working.
    @ViewBuilder private var elapsed: some View {
        if task.phase.isActive {
            TimelineView(.periodic(from: task.startedAt, by: 1)) { context in
                Text(AIAgentTaskText.duration(task.elapsed(now: context.date)))
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(Theme.secondaryText)
        } else {
            Text(AIAgentTaskText.duration(task.elapsed()))
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    /// Folder, model and last activity, when the agent reports them.
    @ViewBuilder private var details: some View {
        let parts = [
            task.project.map { Detail(symbol: "folder", text: $0) },
            task.model.map { Detail(symbol: "cpu", text: AIAgentTaskText.model($0)) },
        ].compactMap { $0 }
        HStack(spacing: 8) {
            ForEach(parts) { part in
                Label(part.text, systemImage: part.symbol)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if task.phase.isActive, let last = task.lastActivityAt {
                TimelineView(.periodic(from: last, by: 5)) { context in
                    Text(lastActivity(at: last, now: context.date))
                        .lineLimit(1)
                }
            }
        }
        .font(.system(size: 9.5))
        .foregroundStyle(Theme.tertiaryText)
    }

    private func lastActivity(at date: Date, now: Date) -> String {
        let ago = now.timeIntervalSince(date)
        let when = ago < 5 ? "now" : "\(AIAgentTaskText.duration(ago)) ago"
        guard let tool = task.activity else { return "Last activity \(when)" }
        return "\(AgentTaskText.activity(tool)) · \(when)"
    }
}

/// "Last: Codex done · api · 4 min ago".
private struct AIAgentTaskHistoryLine: View {
    let history: [AIAgentTaskRecord]
    let excluding: AIAgentTask?

    var body: some View {
        let shownID = excluding.map { "\($0.id).\($0.turn)" }
        if let last = history.first(where: { $0.id != shownID }) {
            HStack(spacing: 5) {
                Image(systemName: symbol(last.outcome))
                    .foregroundStyle(tint(last.outcome))
                Text(text(last))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: 9.5))
            .foregroundStyle(Theme.tertiaryText)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        } else {
            Color.clear
        }
    }

    private func text(_ record: AIAgentTaskRecord) -> String {
        let outcome = switch record.outcome {
        case .completed: "done"
        case .failed: "failed"
        case .interrupted: "stopped"
        }
        let when = record.endedAt.formatted(.relative(presentation: .named))
        return (["Last: \(record.agent.name) \(outcome)", record.project, AIAgentTaskText.duration(record.endedAt.timeIntervalSince(record.startedAt))]
            .compactMap { $0 } + [when]).joined(separator: " · ")
    }

    private func symbol(_ outcome: AIAgentTaskRecord.Outcome) -> String {
        switch outcome {
        case .completed: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .interrupted: "stop.circle.fill"
        }
    }

    private func tint(_ outcome: AIAgentTaskRecord.Outcome) -> Color {
        switch outcome {
        case .completed: ActivityTone.positive.color
        case .failed: ActivityTone.critical.color
        case .interrupted: ActivityTone.warning.color
        }
    }
}
