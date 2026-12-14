import SwiftUI

/// Running and recent agent tasks, above the provider cards: one compact
/// row per agent session. Tapping a row picks it for the collapsed island.
struct AIAgentTaskList: View {
    let monitor: AIAgentTaskMonitor
    let selectedID: String?
    let select: (String) -> Void

    static let rowHeight: CGFloat = 30
    static let maxRows = 2

    var body: some View {
        let tasks = Array(monitor.tasks.sorted(by: Self.order).prefix(Self.maxRows))
        VStack(spacing: 4) {
            ForEach(tasks) { task in
                AIAgentTaskRow(task: task, isSelected: task.id == selectedID)
                    .frame(height: Self.rowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { select(task.id) }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.smooth(duration: 0.3), value: tasks.map(\.id))
    }

    /// Active first, then most recent.
    static func order(_ a: AIAgentTask, _ b: AIAgentTask) -> Bool {
        if a.phase.isActive != b.phase.isActive { return a.phase.isActive }
        return a.updatedAt > b.updatedAt
    }
}

private struct AIAgentTaskRow: View {
    let task: AIAgentTask
    let isSelected: Bool

    var body: some View {
        let accent = AIProviderStyle.accent(task.agent.providerID)
        HStack(spacing: 9) {
            AIAgentTaskIndicator(phase: task.phase, accent: accent)
                .frame(width: 18, height: 18)
            Text(task.agent.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .fixedSize()
            Text(AIAgentTaskText.detail(task))
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(AIAgentTaskText.status(task.phase))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(AIAgentTaskText.tint(task.phase, accent: accent))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.wash(isSelected ? 0.085 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(accent.opacity(isSelected ? 0.45 : 0), lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Working: a rotating arc in the agent's colour. Waiting: a pulsing dot.
/// Finished: a static symbol.
struct AIAgentTaskIndicator: View {
    let phase: AIAgentTaskPhase
    let accent: Color

    var body: some View {
        switch phase {
        case .working:
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360
                ZStack {
                    Circle().stroke(accent.opacity(0.2), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: 0.3)
                        .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(angle))
                }
                .padding(2)
            }
        case .waitingForInput:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ActivityTone.warning.color)
                .symbolEffect(.pulse, options: .repeating)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(ActivityTone.positive.color)
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 12))
                .foregroundStyle(ActivityTone.critical.color)
        case .interrupted:
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(ActivityTone.warning.color)
        case .noUpdates:
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryText)
        }
    }
}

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
        default: task.summary ?? ""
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
}

// MARK: - Collapsed island

/// Left of the notch while an agent works: its indicator.
struct AIAgentTaskCompactLeading: View {
    let monitor: AIAgentTaskMonitor
    let task: () -> AIAgentTask?

    var body: some View {
        if let task = task() {
            AIAgentTaskIndicator(phase: task.phase, accent: AIProviderStyle.accent(task.agent.providerID))
                .frame(width: 15, height: 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
                .help("\(task.agent.name): \(AIAgentTaskText.status(task.phase))")
        }
    }
}

/// Right of the notch: the agent's short name and state.
struct AIAgentTaskCompactTrailing: View {
    let monitor: AIAgentTaskMonitor
    let task: () -> AIAgentTask?

    var body: some View {
        if let task = task() {
            let accent = AIProviderStyle.accent(task.agent.providerID)
            Text(task.phase == .waitingForInput ? "Needs you" : shortName(task.agent))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(AIAgentTaskText.tint(task.phase, accent: accent))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 10)
        }
    }

    private func shortName(_ agent: TaskAgent) -> String {
        switch agent {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini"
        }
    }
}
