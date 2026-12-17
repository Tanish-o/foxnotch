import Foundation

// Foundation only: these types are shared by the log readers, the archive
// and the self-tests, and must not depend on AppKit or SwiftUI.

/// The agents whose own local records hold token usage.
enum AgentUsageSource: String, Codable, CaseIterable, Sendable {
    case claude
    case codex
    case gemini
    case opencode

    /// The provider card the usage belongs to (`AIAgentRegistry`).
    var providerID: String {
        switch self {
        case .claude: "anthropic"
        case .codex: "openai"
        case .gemini: "google"
        case .opencode: "opencode"
        }
    }

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .gemini: "Gemini CLI"
        case .opencode: "OpenCode"
        }
    }

    static func forProvider(_ providerID: String) -> AgentUsageSource? {
        allCases.first { $0.providerID == providerID }
    }
}

/// Token counts of one response or a sum of them. The parts never overlap:
/// `input` is only what was neither read from nor written to a cache, so
/// `total` counts every token once.
struct AgentTokens: Codable, Equatable, Hashable, Sendable {
    var input = 0
    var output = 0
    /// Read from the prompt cache.
    var cacheRead = 0
    /// Written to a 5-minute cache (Claude), or a cache write of unknown length.
    var cacheWrite = 0
    /// Written to Claude's 1-hour cache (priced higher).
    var cacheWriteLong = 0
    /// Reasoning ("thinking") tokens, already included in `output`. Shown
    /// only for information, never added again.
    var reasoning = 0

    var total: Int { input + output + cacheRead + cacheWrite + cacheWriteLong }
    var allCacheWrites: Int { cacheWrite + cacheWriteLong }
    var isEmpty: Bool { total == 0 }

    static func + (lhs: AgentTokens, rhs: AgentTokens) -> AgentTokens {
        AgentTokens(input: lhs.input + rhs.input, output: lhs.output + rhs.output,
                    cacheRead: lhs.cacheRead + rhs.cacheRead, cacheWrite: lhs.cacheWrite + rhs.cacheWrite,
                    cacheWriteLong: lhs.cacheWriteLong + rhs.cacheWriteLong,
                    reasoning: lhs.reasoning + rhs.reasoning)
    }

    static func += (lhs: inout AgentTokens, rhs: AgentTokens) { lhs = lhs + rhs }
}

/// One model response, as an agent recorded it on this Mac. Only numbers,
/// the model's name, the time and the project folder's name are kept:
/// never a prompt, a reply, a file or a path.
struct AgentUsageRecord: Equatable, Sendable {
    var source: AgentUsageSource
    /// Identifies the response across duplicate lines and copied files.
    var key: String
    var date: Date
    var model: String
    /// The last component of the folder the agent ran in; "" when unknown.
    var project: String
    var session: String
    var tokens: AgentTokens
    /// Claude: `usage.speed == "fast"` (premium rate).
    var fast = false
    /// Claude: `usage.inference_geo == "us"` (1.1x on 4.6 and later).
    var usOnly = false
    var webSearches = 0
    /// A cost the agent itself recorded (OpenCode), in USD.
    var reportedCostUSD: Double?
}

/// A plan limit window read from an agent's own log (Codex writes its
/// current limits into each session log).
struct AgentLogLimitWindow: Codable, Equatable, Sendable {
    var minutes: Int?
    var usedPercent: Double
    var resetsAt: Date?
}

struct AgentLogLimits: Codable, Equatable, Sendable {
    var windows: [AgentLogLimitWindow]
    var plan: String?
    var limitReached: Bool
    /// When the agent wrote them: they were true then, not necessarily now.
    var observedAt: Date
}

/// What one log line says, reduced to what FOXNOTCH keeps.
enum AgentLogEvent: Equatable, Sendable {
    case usage(AgentUsageRecord)
    case limits(AgentLogLimits)
}

// MARK: - Shared value readers

enum AgentLogValue {
    /// A non-negative whole number from JSON; anything else is 0. Capped so a
    /// damaged line can't overflow the sums.
    static func int(_ value: Any?) -> Int {
        guard let number = value as? NSNumber else { return 0 }
        let double = number.doubleValue
        guard double.isFinite, double > 0 else { return 0 }
        return Int(min(double, 1e12))
    }

    static func double(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    /// Unix seconds, or milliseconds from agents that write those.
    static func unixDate(_ value: Any?) -> Date? {
        guard let raw = double(value), raw > 0 else { return nil }
        return Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw)
    }

    /// ISO 8601 with or without fractional seconds, or a Unix time.
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return unixDate(value) }
        return isoDate(text)
    }

    private static let isoLock = NSLock()
    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let isoWhole = ISO8601DateFormatter()

    static func isoDate(_ text: String) -> Date? {
        isoLock.lock()
        defer { isoLock.unlock() }
        return isoFractional.date(from: text) ?? isoWhole.date(from: text)
    }

    /// The folder's name, never its path. A worktree inside a repository
    /// still names the repository.
    static func projectName(_ path: String?) -> String {
        guard var path, !path.isEmpty else { return "" }
        if let range = path.range(of: "/.claude/worktrees/") { path = String(path[..<range.lowerBound]) }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let name = (path as NSString).lastPathComponent
        return name == "/" ? "" : name
    }

    /// Byte search before decoding: structural keys are written without
    /// spaces, so a line without them is skipped undecoded.
    static func contains(_ line: Data, _ needle: String) -> Bool {
        line.range(of: Data(needle.utf8)) != nil
    }

    static func object(_ line: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }
}
