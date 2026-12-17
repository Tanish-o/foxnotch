import Foundation

/// Agents whose tasks FOXNOTCH can follow: through their own documented
/// hooks (Claude Code, Codex, Gemini CLI) and/or their own session records
/// on this Mac (Claude Code, Codex, Cursor, OpenCode).
enum TaskAgent: String, CaseIterable, Codable, Sendable {
    case claude, codex, gemini, opencode, cursor

    /// Agents with lifecycle hooks FOXNOTCH can connect (Settings).
    static let hookable: [TaskAgent] = [.claude, .codex, .gemini]

    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .gemini: "Gemini CLI"
        case .opencode: "OpenCode"
        case .cursor: "Cursor"
        }
    }

    /// Short name for the collapsed island.
    var shortName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini"
        case .opencode: "OpenCode"
        case .cursor: "Cursor"
        }
    }

    /// The provider card it belongs to (`AIAgentRegistry`).
    var providerID: String {
        switch self {
        case .claude: "anthropic"
        case .codex: "openai"
        case .gemini: "google"
        case .opencode: "opencode"
        case .cursor: "cursor"
        }
    }

    /// Generic text while working, when there's no task summary.
    var workingText: String {
        switch self {
        case .claude: "Working…"
        case .codex: "Running task…"
        case .gemini, .opencode, .cursor: "Processing…"
        }
    }

    /// Without news for a while, a "working" task is no longer shown as
    /// working ("No updates"). Claude Code writes after every step; a long
    /// command can still be silent for many minutes. Codex and Gemini hooks
    /// fire only at the start and end of a task.
    var quietLimit: TimeInterval {
        switch self {
        case .claude, .cursor, .opencode: 20 * 60
        case .codex, .gemini: 2 * 60 * 60
        }
    }
}

/// One lifecycle event: written by `FoxNotch --agent-hook` (only these
/// fields; nothing else from the hook input is kept) or derived from an
/// agent's session log (`AgentTurnTracker`, `OpenCodeTurnReader`).
struct AgentHookEvent: Codable, Equatable, Sendable {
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
    /// The working folder's name (never its path).
    var project: String? = nil
    var model: String? = nil
    /// The tool the agent last used (its name only).
    var activity: String? = nil
    /// From a session log rather than a hook.
    var fromLog: Bool? = nil
}

/// Where a task is in its life. Kept apart on purpose: a running process
/// isn't a running task, and a finished task isn't a successful one unless
/// the agent said so.
enum AIAgentTaskPhase: Equatable, Sendable {
    case working
    case waitingForInput
    case completed
    case failed(String?)
    /// Interrupted or cancelled by the user, or the agent's process ended
    /// in the middle of the task. No agent records these differently.
    case interrupted
    /// No news for longer than the agent's quiet limit: state unknown.
    case noUpdates

    var isActive: Bool { self == .working || self == .waitingForInput }
    var isFinished: Bool { !isActive && self != .noUpdates }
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
    var project: String? = nil
    var model: String? = nil
    /// The tool the agent last used, and when anything last happened.
    var activity: String? = nil
    var lastActivityAt: Date? = nil
    /// When it finished (completed, failed or stopped).
    var endedAt: Date? = nil
    /// Hooks reported this session: they decide its state from then on,
    /// and the logs only add details.
    var viaHooks = false

    /// How long it ran, or has run so far.
    func elapsed(now: Date = Date()) -> TimeInterval {
        max(0, (endedAt ?? (phase.isActive ? now : updatedAt)).timeIntervalSince(startedAt))
    }
}

/// A finished task, kept for the short history (no prompt text unless the
/// user allows task text).
struct AIAgentTaskRecord: Codable, Equatable, Identifiable, Sendable {
    enum Outcome: String, Codable, Sendable {
        case completed, failed, interrupted
    }

    var id: String
    var agent: TaskAgent
    var outcome: Outcome
    var detail: String?
    var summary: String?
    var project: String?
    var startedAt: Date
    var endedAt: Date

    init?(_ task: AIAgentTask, endedAt: Date) {
        let outcome: Outcome
        switch task.phase {
        case .completed: outcome = .completed
        case .failed(let reason): outcome = .failed; detail = reason
        case .interrupted: outcome = .interrupted
        default: return nil
        }
        id = "\(task.id).\(task.turn)"
        agent = task.agent
        self.outcome = outcome
        summary = task.summary
        project = task.project
        startedAt = task.startedAt
        self.endedAt = endedAt
    }
}

enum AgentTaskText {
    /// First non-empty line, whitespace collapsed, at most 70 characters.
    static func shorten(_ prompt: String) -> String? {
        guard let line = prompt.split(whereSeparator: \.isNewline).lazy
            .map({ $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") })
            .first(where: { !$0.isEmpty }) else { return nil }
        return line.count > 70 ? String(line.prefix(69)) + "…" : line
    }

    /// A tool name as a short activity ("Bash" → "Running a command").
    static func activity(_ tool: String) -> String {
        switch tool {
        case "Bash", "shell", "local_shell", "exec_command", "run_shell_command", "BashOutput": "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit", "apply_patch", "write_file", "replace", "edit": "Editing files"
        case "Read", "read_file", "read_many_files", "view_image": "Reading files"
        case "Grep", "Glob", "LS", "search_file_content", "glob", "list_directory", "grep": "Searching the project"
        case "WebFetch", "WebSearch", "web_fetch", "google_web_search", "web_search": "Searching the web"
        case "Task", "Agent", "spawn_agent": "Running a sub-agent"
        case "TodoWrite", "update_plan", "write_todos": "Updating its plan"
        default: tool.hasPrefix("mcp__") ? "Using a connected tool" : "Using \(tool)"
        }
    }
}
