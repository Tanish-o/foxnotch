import Foundation

/// Claude Code's plan limits, through its documented status-line interface.
///
/// Claude Code runs a user-chosen "status line" command and passes it JSON
/// on stdin; for Pro, Max and Ultra plans that JSON includes
/// `rate_limits.five_hour` and `rate_limits.seven_day` (used percentage and
/// reset time), after the first response of a session. It's the only
/// documented way to read these limits: there is no command or API.
///
/// Connecting (only when the user clicks Connect, and only if no other
/// status line is set) adds this to `~/.claude/settings.json`:
///   "statusLine": { "type": "command", "command": "<FoxNotch> --claude-statusline" }
/// FOXNOTCH then runs briefly for each status-line update, keeps only the
/// `rate_limits` numbers (in Application Support, on this Mac), prints a
/// one-line status ("5h 23% · 7d 41%") and exits. Prompts, paths and other
/// fields of the JSON are ignored. Disconnect removes the entry again.
enum ClaudeStatusLineBridge {
    enum State: Equatable {
        case connected
        /// No status line yet: FOXNOTCH can connect.
        case available
        /// The user has their own status line; FOXNOTCH won't replace it.
        case otherStatusLine
    }

    static let argument = "--claude-statusline"
    static let updatedNotification = Notification.Name("\(AppIdentity.bundleID).claude-statusline-updated")

    private static var settingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/settings.json")
    }

    static var cacheURL: URL {
        AppIdentity.supportDirectory.appending(path: "claude-rate-limits.json")
    }

    static var state: State {
        guard let statusLine = readSettings()?["statusLine"] as? [String: Any] else { return .available }
        let command = statusLine["command"] as? String ?? ""
        // Recognise any FOXNOTCH status-line entry (even if the app moved from
        // DerivedData to /Applications) so we don't block the user.
        if command.contains(argument) && command.localizedCaseInsensitiveContains("foxnotch") {
            return .connected
        }
        return .otherStatusLine
    }

    // MARK: Connect / disconnect

    @discardableResult
    static func connect() -> Bool {
        guard state != .otherStatusLine, let executable = AppIdentity.helperExecutablePath else { return false }
        var settings = readSettings() ?? [:]
        settings["statusLine"] = [
            "type": "command",
            "command": "'\(executable.replacingOccurrences(of: "'", with: "'\\''"))' \(argument)",
        ]
        let ok = writeSettings(settings)
        if ok {
            DistributedNotificationCenter.default().postNotificationName(updatedNotification, object: nil, userInfo: nil, deliverImmediately: true)
        }
        return ok
    }

    /// Updates `~/.claude/settings.json` if a previous FOXNOTCH build wrote a
    /// different executable path (e.g. DerivedData vs /Applications).
    static func refreshCommandPathIfNeeded() {
        guard state == .connected,
              let executable = AppIdentity.helperExecutablePath,
              let statusLine = readSettings()?["statusLine"] as? [String: Any],
              let command = statusLine["command"] as? String,
              !command.contains(executable) else { return }
        _ = connect()
    }

    @discardableResult
    static func disconnect() -> Bool {
        guard state == .connected, var settings = readSettings() else { return false }
        settings.removeValue(forKey: "statusLine")
        try? FileManager.default.removeItem(at: cacheURL)
        let ok = writeSettings(settings)
        if ok {
            DistributedNotificationCenter.default().postNotificationName(updatedNotification, object: nil, userInfo: nil, deliverImmediately: true)
        }
        return ok
    }

    private static func readSettings() -> [String: Any]? {
        guard let data = try? Data(contentsOf: settingsURL) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func writeSettings(_ settings: [String: Any]) -> Bool {
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Keep a copy of the file as it was, once.
            let backup = settingsURL.appendingPathExtension("foxnotch-backup")
            if fileManager.fileExists(atPath: settingsURL.path), !fileManager.fileExists(atPath: backup.path) {
                try? fileManager.copyItem(at: settingsURL, to: backup)
            }
            let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
            try data.write(to: settingsURL, options: .atomic)
            return true
        } catch {
            Log.app.error("Claude status line: couldn't update settings: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: Status-line command (runs inside Claude Code)

    /// `FoxNotch --claude-statusline`: called by Claude Code, not the app.
    static func runStatusLineCommand() -> Never {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any]
        var line = "FOXNOTCH"

        var cache: [String: Any] = (try? Data(contentsOf: cacheURL))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var changed = false

        if let limits = json?["rate_limits"] as? [String: Any], !limits.isEmpty {
            cache["rate_limits"] = limits
            changed = true
            var parts: [String] = []
            for (key, label) in [("five_hour", "5h"), ("seven_day", "7d")] {
                if let used = ((limits[key] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue {
                    parts.append("\(label) \(Int(used.rounded()))%")
                }
            }
            if !parts.isEmpty { line = parts.joined(separator: " · ") }
        }
        if let ctxPct = ((json?["context_window"] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue {
            cache["context_used_pct"] = ctxPct
            changed = true
            if line == "FOXNOTCH" { line = "Ctx \(Int(ctxPct.rounded()))%" }
        }
        if let costUSD = ((json?["cost"] as? [String: Any])?["total_cost_usd"] as? NSNumber)?.doubleValue {
            cache["session_cost_usd"] = costUSD
            changed = true
        }
        if let model = (json?["model"] as? [String: Any])?["display_name"] as? String, !model.isEmpty {
            cache["model_name"] = model
            line = "\(model) · \(line)"
        }
        if changed {
            cache["updated_at"] = Date().timeIntervalSince1970
            if let data = try? JSONSerialization.data(withJSONObject: cache) {
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cacheURL, options: .atomic)
                DistributedNotificationCenter.default().postNotificationName(
                    updatedNotification,
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
            }
        }
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
        exit(0)
    }

    // MARK: Reading

    static func readUsage() throws -> AIAgentUsage {
        guard let data = try? Data(contentsOf: cacheURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw AIAgentError.waiting("Connected. Limits arrive with your next Claude Code reply in Terminal (Claude Code in the Claude desktop app doesn't share them).")
        }
        let asOf = (json["updated_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
        var windows: [AIAgentUsage.Window] = []
        if let limits = json["rate_limits"] as? [String: Any] {
            for (key, label) in [("five_hour", "Session"), ("seven_day", "Weekly"), ("spend_limit", "Spend")] {
                guard let window = limits[key] as? [String: Any],
                      let used = (window["used_percentage"] as? NSNumber)?.doubleValue else { continue }
                let resets = parseResetDate(window["resets_at"])
                // A window past its reset time is no longer true (Claude Code
                // drops it too); don't show the old percentage.
                if let resets, resets < Date() { continue }
                windows.append(.init(label: label, usedPercent: used, resetsAt: resets))
            }
        }
        var notes: [String] = []
        if let ctx = (json["context_used_pct"] as? NSNumber)?.doubleValue {
            notes.append("Context \(Int(ctx.rounded()))%")
        }
        if let cost = (json["session_cost_usd"] as? NSNumber)?.doubleValue, cost > 0 {
            notes.append("Session \(AIUsageFormat.usd(cost))")
        }
        guard !windows.isEmpty else {
            let reason = json["rate_limits"] != nil
                ? "Limits reset since the last Claude Code reply."
                : "Connected. Limits arrive with your next Claude Code reply in Terminal (Claude Code in the Claude desktop app doesn't share them)."
            throw AIAgentError.waiting(reason)
        }
        return AIAgentUsage(windows: windows, limitReached: false, notes: notes, source: "Claude Code status line",
                            asOf: asOf, freshness: .cached)
    }

    static func readSessionNotes() -> (notes: [String], asOf: Date?)? {
        guard let data = try? Data(contentsOf: cacheURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var parts: [String] = []
        if let ctx = (json["context_used_pct"] as? NSNumber)?.doubleValue {
            parts.append("Context \(Int(ctx.rounded()))%")
        }
        if let cost = (json["session_cost_usd"] as? NSNumber)?.doubleValue, cost > 0 {
            parts.append("Session \(AIUsageFormat.usd(cost))")
        }
        guard !parts.isEmpty else { return nil }
        let asOf = (json["updated_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return ([parts.joined(separator: " · ")], asOf)
    }

    private static func parseResetDate(_ raw: Any?) -> Date? {
        if let num = raw as? NSNumber {
            let value = num.doubleValue
            return Date(timeIntervalSince1970: value > 1_000_000_000_000 ? value / 1000 : value)
        }
        if let text = raw as? String {
            return UsagePeriod.parseISO(text)
        }
        return nil
    }

    struct StatsCacheSummary {
        var tokens: Int
        var todayTokens: Int
        var sessions: Int?
        var messages: Int?
        var todayMessages: Int?
        var asOf: Date?
    }

    /// Reads aggregate numeric counters from `~/.claude/stats-cache.json`
    /// (tokens, sessions, messages — zero prompts, transcripts or credentials).
    static func readStatsCacheSummary() -> StatsCacheSummary? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/stats-cache.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        var totalTokens = 0
        if let modelUsage = json["modelUsage"] as? [String: [String: Any]] {
            for stats in modelUsage.values {
                totalTokens += (stats["inputTokens"] as? NSNumber)?.intValue ?? 0
                totalTokens += (stats["outputTokens"] as? NSNumber)?.intValue ?? 0
                totalTokens += (stats["cacheReadInputTokens"] as? NSNumber)?.intValue ?? 0
                totalTokens += (stats["cacheCreationInputTokens"] as? NSNumber)?.intValue ?? 0
            }
        }

        let todayKey = todayDateString(Date())
        var todayTokens = 0
        var dailyTokensSum = 0
        if let daily = json["dailyModelTokens"] as? [[String: Any]] {
            for day in daily {
                let byModel = day["tokensByModel"] as? [String: Any] ?? [:]
                let dayTotal = byModel.values.reduce(0) { $0 + (($1 as? NSNumber)?.intValue ?? 0) }
                dailyTokensSum += dayTotal
                if (day["date"] as? String) == todayKey {
                    todayTokens += dayTotal
                }
            }
        }
        if totalTokens == 0 { totalTokens = dailyTokensSum }

        var todayMessages: Int?
        if let activity = json["dailyActivity"] as? [[String: Any]] {
            for day in activity where (day["date"] as? String) == todayKey {
                todayMessages = (day["messageCount"] as? NSNumber)?.intValue
            }
        }

        let sessions = (json["totalSessions"] as? NSNumber)?.intValue
        let messages = (json["totalMessages"] as? NSNumber)?.intValue
        guard totalTokens > 0 || (sessions ?? 0) > 0 || (messages ?? 0) > 0 else { return nil }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = attrs?[.modificationDate] as? Date
        return StatsCacheSummary(
            tokens: totalTokens,
            todayTokens: todayTokens,
            sessions: sessions,
            messages: messages,
            todayMessages: todayMessages,
            asOf: modified
        )
    }

    private static func todayDateString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
