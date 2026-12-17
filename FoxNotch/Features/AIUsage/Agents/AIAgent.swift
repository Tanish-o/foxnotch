import SwiftUI

// MARK: - Model

/// Where one part of a provider (a CLI or an app) was found on this Mac.
struct AIAgentInstallation: Equatable, Sendable {
    /// The executable or app bundle that was found.
    var location: URL
    /// The same, with symlinks resolved. Two finds with the same resolved
    /// path are one installation.
    var resolved: URL
    /// App bundle identifier, for desktop apps.
    var bundleID: String?
}

/// Whether the provider has a signed-in account, as far as can be told
/// without reading any secret. `detail` names the method ("Claude account"),
/// never a token.
enum AIAgentAuth: Equatable, Sendable {
    case signedIn(String?)
    case signedOut
    /// Can't be determined safely (e.g. a desktop app that exposes nothing).
    case unknown
}

/// The signed-in account, from non-secret profile data the agent keeps
/// locally. Shown truncated; the full value is kept for the tooltip.
struct AIAgentAccount: Equatable, Sendable {
    var name: String?
    /// Verified plan name ("Pro", "Go"); nil when not reported.
    var plan: String?
}

/// Account usage as reported by the agent's own supported interface.
/// Nothing here is estimated.
struct AIAgentUsage: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        /// "Session", "Weekly", "Monthly", ...
        var label: String
        var usedPercent: Double
        var resetsAt: Date?
        /// The window's length, when the agent says (300 = 5 hours).
        var minutes: Int? = nil

        var remainingPercent: Double { min(max(100 - usedPercent, 0), 100) }
    }

    var plan: String?
    var accountName: String?
    var windows: [Window]
    /// The agent itself says a limit is reached.
    var limitReached: Bool
    var notes: [String] = []
    var lifetimeTokens: Int?
    /// Which interface reported it.
    var source: String
    /// When the numbers were true: the fetch time for a live query, or when
    /// the agent last wrote them (Claude Code).
    var asOf = Date()
    /// How the numbers were obtained, shown next to their time.
    var freshness = Freshness.live
    /// Account-wide tokens per day, as the provider reports them (Codex
    /// `account/usage/read`: every device, not only this Mac). Oldest first.
    var accountDays: [AccountDay] = []
    var peakDailyTokens: Int?

    enum Freshness: Equatable, Sendable {
        /// Asked the agent just now.
        case live
        /// Saved earlier by the agent (Claude Code's status line).
        case cached
        /// The newest reading the agent wrote into its session log.
        case sessionLog
        /// Local counts only (no limits).
        case local

        var label: String {
            switch self {
            case .live: "Live"
            case .cached: "Cached"
            case .sessionLog: "From session log"
            case .local: "Local"
            }
        }
    }

    struct AccountDay: Equatable, Sendable {
        /// "2026-12-17" as the provider wrote it.
        var day: String
        var tokens: Int
    }

    /// Warning at 90 % used, reached when the agent says so or a window is
    /// full. No window, no warning: limits are never guessed.
    var level: AIUsageSnapshot.Level {
        if limitReached || windows.contains(where: { $0.usedPercent >= 100 }) { return .limitReached }
        if windows.contains(where: { $0.usedPercent >= 90 }) { return .warning }
        return .normal
    }

    /// The most-used window (the one that will stop you first).
    var mainWindow: Window? { windows.max { $0.usedPercent < $1.usedPercent } }
}

/// Whether a part can report account usage at all.
enum AIAgentUsageSupport: Equatable, Sendable {
    case supported
    /// Supported once the user connects it (Claude Code's status line).
    case needsConnection(String)
    /// Why not, in one sentence.
    case notSupported(String)
}

enum AIAgentKind: Sendable { case commandLine, app }

/// The usage part of a provider card.
enum AIAgentUsageState: Equatable {
    case notSupported(String)
    /// Usage is available after a one-time connection the user starts.
    case needsConnection(String)
    /// Usage is available once the agent is signed in.
    case needsSignIn
    /// Connected, but no numbers yet (e.g. no Claude Code session since).
    case waiting(String)
    case loading
    case loaded(AIAgentUsage)
    case failed(String, last: AIAgentUsage?)

    var usage: AIAgentUsage? {
        switch self {
        case .loaded(let usage): usage
        case .failed(_, let last): last
        default: nil
        }
    }
}

/// One part of a provider found on this Mac (Claude Code CLI, Claude app).
struct AIAgentComponent: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: AIAgentKind
    var installation: AIAgentInstallation
    /// The CLI ran (`--version` succeeded). nil for apps / not checked yet.
    var executableWorks: Bool?
    /// nil when it can't be told (a Node script runs as `node`).
    var running: Bool?
}

/// One card: everything FOXNOTCH knows about one provider, merged from all
/// its parts. The states are kept apart: installed (`components`), runs
/// (`executableWorks`), signed in (`auth`), usage (`usage`).
struct AIProviderCard: Identifiable, Equatable {
    let id: String
    let name: String
    let symbolName: String
    var components: [AIAgentComponent]
    var auth: AIAgentAuth = .unknown
    var account: AIAgentAccount?
    var usage: AIAgentUsageState
    var lastChecked: Date?
    /// Token usage from the agent's own local logs (when the user turned
    /// on local history), separate from plan limits.
    var history: AgentUsageSummary?

    var isRunning: Bool { components.contains { $0.running == true } }
    /// A CLI exists and ran. nil when there is no CLI or it wasn't checked.
    var executableWorks: Bool? {
        let checked = components.compactMap(\.executableWorks)
        return checked.isEmpty ? nil : checked.contains(true)
    }
    var appComponent: AIAgentComponent? { components.first { $0.kind == .app } }
    var plan: String? { usage.usage?.plan ?? account?.plan }
    var accountName: String? { account?.name ?? usage.usage?.accountName }
}

// MARK: - Provider look

enum AIProviderStyle {
    static func accent(_ providerID: String) -> Color {
        switch providerID {
        case "anthropic": Color(red: 0.85, green: 0.47, blue: 0.34)   // Claude orange
        case "openai": Color(red: 0.31, green: 0.6, blue: 1.0)        // Codex blue
        case "google": Color(red: 0.42, green: 0.55, blue: 1.0)
        case "perplexity": Color(red: 0.13, green: 0.72, blue: 0.72)
        case "ollama", "cursor": Color(light: NSColor(white: 0.3, alpha: 1), dark: NSColor(white: 0.85, alpha: 1))
        default: Theme.purpleLight
        }
    }
}

// MARK: - Integration

/// One part of an AI provider that FOXNOTCH knows how to find, and what it
/// can safely learn about it.
///
/// Rules for every integration:
/// - Look only in the usual install locations and the agent's own config
///   directory; never scan the disk.
/// - Never read, copy, show or send a token, password or key.
/// - Usage only through the agent's own supported interface.
/// - Never read prompts, conversations or other personal files.
protocol AIAgentIntegration: Sendable {
    var id: String { get }
    /// Parts with the same provider are merged into one card.
    var providerID: String { get }
    var name: String { get }
    var kind: AIAgentKind { get }
    var usageSupport: AIAgentUsageSupport { get }

    /// Finds the part. Must be quick: file-system checks only.
    func locate() -> AIAgentInstallation?
    func authStatus(_ installation: AIAgentInstallation) async -> AIAgentAuth
    func account(_ installation: AIAgentInstallation) async -> AIAgentAccount?
    func fetchUsage(_ installation: AIAgentInstallation) async throws -> AIAgentUsage
    /// nil when this part's process can't be recognised.
    func isRunning(_ installation: AIAgentInstallation, processes: RunningProcesses) -> Bool?
}

extension AIAgentIntegration {
    func authStatus(_ installation: AIAgentInstallation) async -> AIAgentAuth { .unknown }
    func account(_ installation: AIAgentInstallation) async -> AIAgentAccount? { nil }

    func fetchUsage(_ installation: AIAgentInstallation) async throws -> AIAgentUsage {
        throw AIAgentError.unsupported
    }

    func isRunning(_ installation: AIAgentInstallation, processes: RunningProcesses) -> Bool? {
        if let bundleID = installation.bundleID { return processes.isAppRunning(bundleID) }
        return processes.contains(executable: installation.resolved)
    }
}

enum AIAgentError: LocalizedError {
    case unsupported
    case timedOut
    /// The agent says no account is signed in.
    case signedOut
    case waiting(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: "Usage not supported"
        case .timedOut: "The agent didn't answer in time"
        case .signedOut: "Sign in to see usage"
        case .waiting(let message), .failed(let message): message
        }
    }
}

// MARK: - Registry

/// Every provider FOXNOTCH can discover, in card order, with the parts
/// that belong to it. To add one, write an integration
/// (`AIProviderIntegrations.swift`) and list it here.
enum AIAgentRegistry {
    struct Provider {
        let id: String
        let name: String
        let symbolName: String
        let parts: [any AIAgentIntegration]
    }

    static let providers: [Provider] = [
        Provider(id: "anthropic", name: "Claude", symbolName: "asterisk", parts: [
            ClaudeCodeIntegration(),
            DesktopAppIntegration(id: "app.claude", providerID: "anthropic", bundleIDs: ["com.anthropic.claudefordesktop"],
                                  name: "Claude app", reason: "The Claude app doesn't expose plan usage to other apps."),
        ]),
        Provider(id: "openai", name: "Codex", symbolName: "chevron.left.forwardslash.chevron.right", parts: [
            CodexIntegration(),
            DesktopAppIntegration(id: "app.codex", providerID: "openai", bundleIDs: ["com.openai.codex"],
                                  name: "Codex app", reason: "Usage comes from the Codex CLI inside the app."),
            DesktopAppIntegration(id: "app.chatgpt", providerID: "openai", bundleIDs: ["com.openai.chat"],
                                  name: "ChatGPT app", reason: "The ChatGPT app doesn't expose message limits to other apps."),
        ]),
        Provider(id: "google", name: "Gemini", symbolName: "sparkle", parts: [
            GeminiCLIIntegration(),
            DesktopAppIntegration(id: "app.gemini", providerID: "google", bundleIDs: ["com.google.GeminiMacOS"],
                                  name: "Gemini app", reason: "The Gemini app doesn't expose usage to other apps."),
        ]),
        Provider(id: "perplexity", name: "Perplexity", symbolName: "magnifyingglass", parts: [
            DesktopAppIntegration(id: "app.perplexity", providerID: "perplexity", bundleIDs: ["ai.perplexity.mac"],
                                  name: "Perplexity app", reason: "Perplexity doesn't expose usage to other apps."),
        ]),
        Provider(id: "cursor", name: "Cursor", symbolName: "cursorarrow.rays", parts: [
            OtherCLIIntegration(id: "cursor-agent", providerID: "cursor", name: "Cursor CLI", executable: "cursor-agent",
                                reason: "Cursor has no public usage interface and keeps no token counts on this Mac."),
            DesktopAppIntegration(id: "app.cursor", providerID: "cursor", bundleIDs: ["com.todesktop.230313mzl4w4u92"],
                                  name: "Cursor app", reason: "Cursor doesn't expose plan usage to other apps."),
        ]),
        Provider(id: "windsurf", name: "Windsurf", symbolName: "wind", parts: [
            DesktopAppIntegration(id: "app.windsurf", providerID: "windsurf", bundleIDs: ["com.exafunction.windsurf"],
                                  name: "Windsurf app", reason: "Windsurf doesn't expose plan usage to other apps."),
        ]),
        Provider(id: "github", name: "GitHub Copilot", symbolName: "terminal", parts: [
            OtherCLIIntegration(id: "copilot-cli", providerID: "github", name: "Copilot CLI", executable: "copilot",
                                reason: "Copilot CLI has no command that reports plan usage."),
        ]),
        Provider(id: "qwen", name: "Qwen Code", symbolName: "terminal", parts: [
            OtherCLIIntegration(id: "qwen", providerID: "qwen", name: "Qwen Code", executable: "qwen",
                                reason: "Qwen Code has no command that reports quota."),
        ]),
        Provider(id: "amp", name: "Amp", symbolName: "bolt", parts: [
            OtherCLIIntegration(id: "amp", providerID: "amp", name: "Amp", executable: "amp",
                                reason: "Amp has no command that reports plan usage."),
        ]),
        Provider(id: "opencode", name: "OpenCode", symbolName: "terminal", parts: [
            OtherCLIIntegration(id: "opencode", providerID: "opencode", name: "OpenCode", executable: "opencode",
                                reason: "No account limits of its own (it uses your providers'); token history from its database."),
        ]),
        Provider(id: "aider", name: "Aider", symbolName: "terminal", parts: [
            OtherCLIIntegration(id: "aider", providerID: "aider", name: "Aider", executable: "aider",
                                reason: "Uses your providers' keys; it has no account limits of its own."),
        ]),
        Provider(id: "goose", name: "Goose", symbolName: "terminal", parts: [
            OtherCLIIntegration(id: "goose", providerID: "goose", name: "Goose", executable: "goose",
                                reason: "Uses your providers' keys; it has no account limits of its own."),
        ]),
        Provider(id: "ollama", name: "Ollama", symbolName: "cpu", parts: [
            OtherCLIIntegration(id: "ollama", providerID: "ollama", name: "Ollama", executable: "ollama",
                                reason: "Runs models on this Mac: there are no account limits."),
        ]),
    ]

    /// Every part, for Settings.
    static var all: [any AIAgentIntegration] { providers.flatMap(\.parts) }

    static func part(_ id: String) -> (any AIAgentIntegration)? {
        all.first { $0.id == id }
    }
}
