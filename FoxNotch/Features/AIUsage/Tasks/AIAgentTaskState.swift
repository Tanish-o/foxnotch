import Foundation

/// Agents whose task lifecycle FOXNOTCH can follow, through their own
/// documented hooks.
enum TaskAgent: String, CaseIterable, Codable, Sendable {
    case claude, codex, gemini

    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .gemini: "Gemini CLI"
        }
    }

    /// The provider card it belongs to (`AIAgentRegistry`).
    var providerID: String {
        switch self {
        case .claude: "anthropic"
        case .codex: "openai"
        case .gemini: "google"
        }
    }

    /// Generic text while working, when there's no task summary.
    var workingText: String {
        switch self {
        case .claude: "Working…"
        case .codex: "Running task…"
        case .gemini: "Processing…"
        }
    }

    /// Without a hook for a while, a "working" task is no longer shown as
    /// working. Claude Code sends a heartbeat after every tool use, the
    /// others only at the start and end of a task.
    var quietLimit: TimeInterval {
        switch self {
        case .claude: 20 * 60
        case .codex, .gemini: 2 * 60 * 60
        }
    }
}

/// One lifecycle event, as written by `FoxNotch --agent-hook` (only these
/// fields; nothing else from the hook input is kept).
struct AgentHookEvent: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// A prompt was submitted: the agent starts working.
        case started
        /// Still working (Claude Code: after a tool use).
        case heartbeat
        /// The agent needs the user (permission, question).
        case waiting
        case completed
        case failed
        case interrupted
        /// The session closed.
        case ended
    }

    var agent: TaskAgent
    var session: String
    var kind: Kind
    /// First line of the prompt, shortened (only if the user allows it).
    var summary: String?
    /// Short failure reason ("rate_limit").
    var detail: String?
    var time: Date
}

/// Where a task is in its life. Kept apart on purpose: a running process
/// isn't a running task, and a finished task isn't a successful one unless
/// the agent said so.
enum AIAgentTaskPhase: Equatable, Sendable {
    case working
    case waitingForInput
    case completed
    case failed(String?)
    case interrupted
    /// No hook for longer than the agent's quiet limit: state unknown.
    case noUpdates

    var isActive: Bool { self == .working || self == .waitingForInput }
}

/// One agent session's current task.
struct AIAgentTask: Identifiable, Equatable {
    /// agent + session id.
    let id: String
    let agent: TaskAgent
    var summary: String?
    var phase: AIAgentTaskPhase
    var startedAt: Date
    var updatedAt: Date
    /// Increments with each new prompt, so a completion is shown once per
    /// task, not once per hook.
    var turn: Int
}
