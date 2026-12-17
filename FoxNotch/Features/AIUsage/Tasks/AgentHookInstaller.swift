import Foundation

/// Adds or removes FOXNOTCH's lifecycle hooks in an agent's own settings,
/// only when the user clicks Connect / Disconnect. Only entries whose
/// command is FOXNOTCH's are touched; everything else is kept. A copy of
/// each file is kept once before the first change (`.foxnotch-backup`).
///
/// - Claude Code: `~/.claude/settings.json` › `hooks` (async, so Claude
///   never waits for FOXNOTCH).
/// - Codex: a marked block of `[[hooks.<Event>]]` tables at the end of
///   `~/.codex/config.toml`. Codex lists new hooks as untrusted until you
///   review them in Codex.
/// - Gemini CLI: `~/.gemini/settings.json` › `hooks`.
enum AgentHookInstaller {
    enum State: Equatable {
        case notInstalled
        case available
        case connected
    }

    static func command(for agent: TaskAgent) -> String? {
        guard let executable = AppIdentity.helperExecutablePath else { return nil }
        return "'\(executable.replacingOccurrences(of: "'", with: "'\\''"))' \(AgentHookBridge.argument) \(agent.rawValue)"
    }

    private static let marker = AgentHookBridge.argument

    static func events(for agent: TaskAgent) -> [String] {
        switch agent {
        case .claude: ["UserPromptSubmit", "PostToolUse", "Stop", "StopFailure", "Interrupt", "Notification", "SessionEnd"]
        case .codex: ["UserPromptSubmit", "Stop", "Interrupt", "SessionEnd"]
        case .gemini: ["BeforeAgent", "AfterAgent", "Notification", "SessionEnd"]
        case .opencode, .cursor: []
        }
    }

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    private static func settingsURL(_ agent: TaskAgent) -> URL {
        switch agent {
        case .claude: home.appending(path: ".claude/settings.json")
        case .codex: home.appending(path: ".codex/config.toml")
        case .gemini: home.appending(path: ".gemini/settings.json")
        // No hooks: never written (see `connect`).
        case .opencode: home.appending(path: ".config/opencode/opencode.json")
        case .cursor: home.appending(path: ".cursor/settings.json")
        }
    }

    static func state(_ agent: TaskAgent, installed: Bool) -> State {
        guard installed, TaskAgent.hookable.contains(agent) else { return .notInstalled }
        switch agent {
        case .opencode, .cursor:
            return .notInstalled
        case .codex:
            let text = (try? String(contentsOf: settingsURL(agent), encoding: .utf8)) ?? ""
            return text.contains(blockStart) ? .connected : .available
        case .claude, .gemini:
            let hooks = readJSON(settingsURL(agent))?["hooks"] as? [String: Any] ?? [:]
            let connected = events(for: agent).allSatisfy { event in
                (hooks[event] as? [[String: Any]] ?? []).contains(where: isOurs)
            }
            return connected ? .connected : .available
        }
    }

    @discardableResult
    static func connect(_ agent: TaskAgent) -> Bool {
        guard TaskAgent.hookable.contains(agent), let command = command(for: agent) else { return false }
        switch agent {
        case .opencode, .cursor: return false
        case .codex: return connectCodex(command)
        case .claude, .gemini:
            var settings = readJSON(settingsURL(agent)) ?? [:]
            var hooks = settings["hooks"] as? [String: Any] ?? [:]
            for event in events(for: agent) {
                var groups = (hooks[event] as? [[String: Any]] ?? []).filter { !isOurs($0) }
                var handler: [String: Any] = ["type": "command", "command": command]
                if agent == .claude {
                    handler["timeout"] = 5
                    handler["async"] = true
                } else {
                    handler["name"] = "foxnotch"
                    handler["timeout"] = 5000
                }
                var group: [String: Any] = ["hooks": [handler]]
                if agent == .gemini { group["matcher"] = "*" }
                groups.append(group)
                hooks[event] = groups
            }
            settings["hooks"] = hooks
            return writeJSON(settings, to: settingsURL(agent))
        }
    }

    @discardableResult
    static func disconnect(_ agent: TaskAgent) -> Bool {
        switch agent {
        case .opencode, .cursor: return true
        case .codex: return disconnectCodex()
        case .claude, .gemini:
            guard var settings = readJSON(settingsURL(agent)), var hooks = settings["hooks"] as? [String: Any] else { return true }
            for (event, value) in hooks {
                guard let groups = value as? [[String: Any]] else { continue }
                let kept = groups.filter { !isOurs($0) }
                hooks[event] = kept.isEmpty ? nil : kept
            }
            settings["hooks"] = hooks.isEmpty ? nil : hooks
            return writeJSON(settings, to: settingsURL(agent))
        }
    }

    /// FOXNOTCH's own entries (any FOXNOTCH build: installed or Xcode), so
    /// reconnecting replaces an entry left by an older build's path.
    private static func isOurs(_ group: [String: Any]) -> Bool {
        (group["hooks"] as? [[String: Any]] ?? []).contains {
            guard let command = $0["command"] as? String else { return false }
            return command.contains(marker) && command.localizedCaseInsensitiveContains("foxnotch")
        }
    }

    // MARK: Codex (TOML)

    private static let blockStart = "# >>> \(AppIdentity.appName) task monitoring (added by \(AppIdentity.appName); use Disconnect to remove) >>>"
    private static let blockEnd = "# <<< \(AppIdentity.appName) task monitoring <<<"

    private static func connectCodex(_ command: String) -> Bool {
        let url = settingsURL(.codex)
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        text = removingCodexBlock(from: text)
        // TOML literal string: the command contains no single quotes
        // except the escaped path, so use a basic string instead.
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var block = ["", blockStart]
        for event in events(for: .codex) {
            block += [
                "[[hooks.\(event)]]",
                "[[hooks.\(event).hooks]]",
                "type = \"command\"",
                "command = \"\(escaped)\"",
                "timeout = 5",
            ]
        }
        block.append(blockEnd)
        if !text.hasSuffix("\n"), !text.isEmpty { text += "\n" }
        text += block.joined(separator: "\n") + "\n"
        return write(Data(text.utf8), to: url)
    }

    private static func disconnectCodex() -> Bool {
        let url = settingsURL(.codex)
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains(blockStart) else { return true }
        return write(Data(removingCodexBlock(from: text).utf8), to: url)
    }

    private static func removingCodexBlock(from text: String) -> String {
        guard let start = text.range(of: "\n" + blockStart) ?? text.range(of: blockStart),
              let end = text.range(of: blockEnd, range: start.upperBound..<text.endIndex) else { return text }
        var result = text
        var upper = end.upperBound
        if upper < result.endIndex, result[upper] == "\n" { upper = result.index(after: upper) }
        result.removeSubrange(start.lowerBound..<upper)
        return result
    }

    // MARK: Files

    private static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func writeJSON(_ object: [String: Any], to url: URL) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return false
        }
        return write(data, to: url)
    }

    private static func write(_ data: Data, to url: URL) -> Bool {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let backup = url.appendingPathExtension("foxnotch-backup")
            if fileManager.fileExists(atPath: url.path), !fileManager.fileExists(atPath: backup.path) {
                try? fileManager.copyItem(at: url, to: backup)
            }
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            Log.app.error("Agent hooks: couldn't update \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
