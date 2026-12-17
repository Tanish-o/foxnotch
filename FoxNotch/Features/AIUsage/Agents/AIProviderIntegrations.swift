import Foundation

// MARK: - Codex

/// OpenAI Codex CLI, on its own or bundled in the Codex app.
/// - Sign-in: `codex login status` (says which method, prints no secret).
/// - Usage, plan and account: `codex app-server` (see
///   `CodexAppServerClient`).
struct CodexIntegration: AIAgentIntegration {
    let id = "codex"
    let providerID = "openai"
    let name = "Codex CLI"
    let kind = AIAgentKind.commandLine
    let usageSupport = AIAgentUsageSupport.supported

    func locate() -> AIAgentInstallation? {
        AIAgentDiscoveryService.findExecutable(named: ["codex"], extraPaths: [
            "/Applications/Codex.app/Contents/Resources/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex",
        ])
    }

    func authStatus(_ installation: AIAgentInstallation) async -> AIAgentAuth {
        guard let output = await AIAuthenticationStatusService.run(installation.location, ["login", "status"]) else {
            return .unknown
        }
        let text = output.text.lowercased()
        if text.contains("not logged in") { return .signedOut }
        guard text.contains("logged in") else { return .unknown }
        if text.contains("chatgpt") { return .signedIn("ChatGPT account") }
        if text.contains("api key") { return .signedIn("API key") }
        return .signedIn(nil)
    }

    func fetchUsage(_ installation: AIAgentInstallation) async throws -> AIAgentUsage {
        try await CodexAppServerClient.readUsage(executable: installation.location)
    }
}

// MARK: - Claude Code

/// Anthropic's Claude Code CLI.
///
/// Sign-in: Claude Code is often signed in through the Claude desktop app,
/// which handles its authentication. Then `claude auth status` (which only
/// checks the CLI's own stored login) says "not logged in" although Claude
/// Code works. So the account profile Claude Code keeps in `~/.claude.json`
/// (`oauthAccount`: name and plan, no credentials) counts as signed in too.
/// Only these profile fields are read from that file.
///
/// Usage, in this order (each labelled with how fresh it is):
/// 1. Live: Claude Code's own `get_usage` control request
///    (`ClaudeUsageClient`), which Claude Code answers with its sign-in.
///    On by default (Settings › AI Agents); retried with backoff.
/// 2. Cached: the limits Claude Code last gave FOXNOTCH's status-line
///    command, if the user connected it (`ClaudeStatusLineBridge`).
/// 3. Local: Claude Code's own `stats-cache.json` totals and hook turn
///    counts, without limits.
struct ClaudeCodeIntegration: AIAgentIntegration {
    let id = "claude-code"
    let providerID = "anthropic"
    let name = "Claude Code"
    let kind = AIAgentKind.commandLine
    let usageSupport = AIAgentUsageSupport.supported

    func locate() -> AIAgentInstallation? {
        AIAgentDiscoveryService.findExecutable(named: ["claude"])
    }

    func authStatus(_ installation: AIAgentInstallation) async -> AIAgentAuth {
        if Self.profile() != nil { return .signedIn("Claude account") }
        guard let output = await AIAuthenticationStatusService.run(installation.location, ["auth", "status"]),
              let start = output.text.firstIndex(of: "{"),
              let data = String(output.text[start...]).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let loggedIn = json["loggedIn"] as? Bool
        else { return .unknown }
        guard loggedIn else { return .signedOut }
        let method = (json["authMethod"] as? String)?.lowercased() ?? ""
        return .signedIn(method.contains("key") ? "API key" : "Claude account")
    }

    func account(_ installation: AIAgentInstallation) async -> AIAgentAccount? {
        guard let profile = Self.profile() else { return nil }
        let name = (profile["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (profile["emailAddress"] as? String)
        return AIAgentAccount(name: name, plan: (profile["organizationType"] as? String).flatMap(Self.planName))
    }

    func fetchUsage(_ installation: AIAgentInstallation) async throws -> AIAgentUsage {
        var liveNote: String?
        switch await ClaudeLiveLimits.shared.read(executable: installation.location) {
        case .report(let report) where !report.windows.isEmpty:
            return AIAgentUsage(plan: report.plan, windows: report.windows.map {
                AIAgentUsage.Window(label: $0.label, usedPercent: $0.usedPercent, resetsAt: $0.resetsAt, minutes: $0.minutes)
            }, limitReached: report.windows.contains { $0.usedPercent >= 100 },
               source: "Claude Code (get_usage)", asOf: report.observedAt, freshness: .live)
        case .report:
            liveNote = "Claude Code reports no plan limits for this sign-in."
        case .failed(let note):
            liveNote = note
        case .skipped:
            break
        }
        do {
            var usage = try ClaudeStatusLineBridge.readUsage()
            if let liveNote { usage.notes.append(liveNote) }
            return usage
        } catch AIAgentError.waiting(let message) {
            return try localUsage(waitingMessage: liveNote ?? message)
        }
    }

    /// Without limits: Claude Code's own totals and FOXNOTCH's hook counts.
    private func localUsage(waitingMessage message: String) throws -> AIAgentUsage {
        let stats = ClaudeStatusLineBridge.readStatsCacheSummary()
        let hookCounts = AgentHookBridge.counts(for: .claude)
        let sessionNotes = ClaudeStatusLineBridge.readSessionNotes()
        guard stats != nil || sessionNotes != nil || hookCounts != nil else { throw AIAgentError.waiting(message) }
        var notes: [String] = []
        if let sessionNotes { notes.append(contentsOf: sessionNotes.notes) }
        if let stats {
            var parts: [String] = []
            if let sessions = stats.sessions { parts.append("\(sessions) sessions") }
            if let messages = stats.messages { parts.append("\(messages) msgs") }
            if !parts.isEmpty { notes.append(parts.joined(separator: " · ")) }
        } else if let hookCounts {
            notes.append("Today: \(hookCounts.today) turns · \(hookCounts.total) total")
        }
        notes.append(message)
        return AIAgentUsage(
            windows: [],
            limitReached: false,
            notes: notes,
            // Claude Code's own all-time total (its /stats cache).
            lifetimeTokens: (stats?.tokens ?? 0) > 0 ? stats?.tokens : nil,
            source: sessionNotes != nil ? "Claude Code status line" : (stats != nil ? "Claude Code stats cache" : "FOXNOTCH hooks"),
            asOf: sessionNotes?.asOf ?? stats?.asOf ?? hookCounts?.updatedAt ?? Date(),
            freshness: .local
        )
    }

    func isRunning(_ installation: AIAgentInstallation, processes: RunningProcesses) -> Bool? {
        // Installed as versions/<version>; the link points at the current one.
        processes.contains(executable: installation.resolved)
            || processes.containsAny(inDirectory: installation.resolved.deletingLastPathComponent())
    }

    /// `oauthAccount` from `~/.claude.json`: profile only (name, plan).
    private static func profile() -> [String: Any]? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = json["oauthAccount"] as? [String: Any],
              account["accountUuid"] != nil
        else { return nil }
        return account
    }

    private static func planName(_ organizationType: String) -> String? {
        switch organizationType.lowercased() {
        case "claude_pro": "Pro"
        case "claude_max": "Max"
        case "claude_ultra": "Ultra"
        case "claude_team": "Team"
        case "claude_enterprise": "Enterprise"
        default: nil
        }
    }
}

// MARK: - Gemini CLI

/// Google's Gemini CLI.
/// - Sign-in: the method it is set to use (`~/.gemini/settings.json`, a
///   setting, not a secret), plus whether its credentials file exists. The
///   credentials file itself is never opened.
/// - Account: the active Google account it lists in
///   `~/.gemini/google_accounts.json` (an address, no credentials).
/// - Usage: only inside a session (`/stats`).
struct GeminiCLIIntegration: AIAgentIntegration {
    let id = "gemini-cli"
    let providerID = "google"
    let name = "Gemini CLI"
    let kind = AIAgentKind.commandLine

    let usageSupport = AIAgentUsageSupport.notSupported(
        "Google publishes no Gemini quota for the CLI or the app; token history comes from the CLI's own session files."
    )

    /// Only the content-free turn counts from FOXNOTCH's own task hooks
    /// (when connected in Settings › AI Agents); no quota is available.
    func fetchUsage(_ installation: AIAgentInstallation) async throws -> AIAgentUsage {
        guard let counts = AgentHookBridge.counts(for: .gemini), counts.total > 0 else {
            throw AIAgentError.waiting("Google publishes no Gemini usage or quota.")
        }
        return AIAgentUsage(
            windows: [],
            limitReached: false,
            notes: ["Today: \(counts.today) turns · \(counts.total) total", "Google doesn't publish Gemini quota"],
            lifetimeTokens: nil,
            source: "Gemini CLI (FOXNOTCH hooks)",
            asOf: counts.updatedAt ?? Date()
        )
    }

    private var directory: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".gemini") }

    func locate() -> AIAgentInstallation? {
        AIAgentDiscoveryService.findExecutable(named: ["gemini"])
    }

    func authStatus(_ installation: AIAgentInstallation) async -> AIAgentAuth {
        let hasOAuthCreds = FileManager.default.fileExists(atPath: directory.appending(path: "oauth_creds.json").path)
        if let data = try? Data(contentsOf: directory.appending(path: "settings.json")),
           let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let selected = ((settings["security"] as? [String: Any])?["auth"] as? [String: Any])?["selectedType"] as? String
                ?? settings["selectedAuthType"] as? String
            switch selected {
            case "oauth-personal":
                return hasOAuthCreds ? .signedIn("Google account") : .signedOut
            case "gemini-api-key": return .signedIn("Gemini API key")
            case "vertex-ai": return .signedIn("Vertex AI")
            case "cloud-shell": return .signedIn("Cloud Shell")
            case "compute-default-credentials": return .signedIn("Google Cloud")
            case nil: break
            default: return .unknown
            }
        }
        if hasOAuthCreds, await account(installation) != nil {
            return .signedIn("Google account")
        }
        return .signedOut
    }

    func account(_ installation: AIAgentInstallation) async -> AIAgentAccount? {
        guard let data = try? Data(contentsOf: directory.appending(path: "google_accounts.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let active = json["active"] as? String, !active.isEmpty
        else { return nil }
        return AIAgentAccount(name: active, plan: nil)
    }

    /// It runs as a Node script, so its process is just `node`.
    func isRunning(_ installation: AIAgentInstallation, processes: RunningProcesses) -> Bool? {
        nil
    }
}

// MARK: - Other command-line agents

/// A command-line agent FOXNOTCH can find but that has no usage interface.
struct OtherCLIIntegration: AIAgentIntegration {
    let id: String
    let providerID: String
    let name: String
    let executable: String
    let reason: String
    let kind = AIAgentKind.commandLine
    var usageSupport: AIAgentUsageSupport { .notSupported(reason) }

    func locate() -> AIAgentInstallation? {
        AIAgentDiscoveryService.findExecutable(named: [executable])
    }

    func isRunning(_ installation: AIAgentInstallation, processes: RunningProcesses) -> Bool? {
        // Script-based tools (Python, Node) run as their interpreter.
        let isNative = installation.resolved.pathExtension.isEmpty
            && !installation.resolved.path.contains("/node_modules/")
        return isNative ? processes.contains(executable: installation.resolved) : nil
    }
}

// MARK: - Desktop apps

/// A desktop AI app. Installed and running are known; sign-in and usage
/// are not exposed by these apps.
struct DesktopAppIntegration: AIAgentIntegration {
    let id: String
    let providerID: String
    let bundleIDs: [String]
    let name: String
    let reason: String
    let kind = AIAgentKind.app
    var usageSupport: AIAgentUsageSupport { .notSupported(reason) }

    func locate() -> AIAgentInstallation? {
        AIAgentDiscoveryService.findApp(bundleIDs: bundleIDs)
    }
}
