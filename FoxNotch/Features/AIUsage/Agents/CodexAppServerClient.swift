import Foundation

/// Asks the installed Codex CLI for the signed-in account's rate limits
/// through `codex app-server`, the JSON-RPC interface Codex provides for
/// editor integrations (`account/rateLimits/read`, `account/usage/read`).
///
/// Codex makes the request with its own sign-in; FOXNOTCH never sees a
/// token. The process is started for one query and stopped right after
/// (about a second), at most every few minutes.
enum CodexAppServerClient {
    static func readUsage(executable: URL, timeout: TimeInterval = 15) async throws -> AIAgentUsage {
        try await Task.detached(priority: .utility) {
            try readBlocking(executable: executable, timeout: timeout)
        }.value
    }

    private static func readBlocking(executable: URL, timeout: TimeInterval) throws -> AIAgentUsage {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["app-server"]
        process.environment = AIAuthenticationStatusService.environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw AIAgentError.failed("Couldn't start Codex") }

        var timedOut = false
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
            if process.isRunning {
                timedOut = true
                process.terminate()
            }
        }

        let requests: [[String: Any]] = [
            ["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "foxnotch", "title": "FOXNOTCH", "version": "1.0"]]],
            ["method": "initialized"],
            ["id": 2, "method": "account/rateLimits/read"],
            ["id": 3, "method": "account/usage/read"],
            ["id": 4, "method": "account/read", "params": ["refreshToken": false]],
        ]
        for request in requests {
            guard var line = try? JSONSerialization.data(withJSONObject: request) else { continue }
            line.append(0x0A)
            input.fileHandleForWriting.write(line)
        }

        var rateLimits: [String: Any]?
        var usage: [String: Any]?
        var account: [String: Any]?
        var rateLimitError: String?
        var pending = Data()
        let handle = output.fileHandleForReading
        reading: while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let id = message["id"] as? Int else { continue }
                if id == 2 {
                    rateLimits = message["result"] as? [String: Any]
                    if rateLimits == nil {
                        rateLimitError = (message["error"] as? [String: Any])?["message"] as? String ?? "No usage reported"
                    }
                } else if id == 3 {
                    usage = message["result"] as? [String: Any] ?? [:]
                } else if id == 4 {
                    account = message["result"] as? [String: Any] ?? [:]
                }
                if (rateLimits != nil || rateLimitError != nil) && usage != nil && account != nil { break reading }
            }
        }
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()

        guard let rateLimits else {
            if timedOut { throw AIAgentError.timedOut }
            if let account, account["account"] is NSNull || (account["account"] == nil && account["requiresOpenaiAuth"] as? Bool == true) {
                throw AIAgentError.signedOut
            }
            throw AIAgentError.failed(Self.friendly(rateLimitError))
        }
        var result = parse(rateLimits: rateLimits, usage: usage)
        // Only the account's address, for the card; nothing else is kept.
        if let details = account?["account"] as? [String: Any] {
            result.accountName = details["email"] as? String
            if result.plan == nil, let plan = details["planType"] as? String { result.plan = planName(plan) }
        }
        return result
    }

    /// Codex's error text can mention internal details; keep it short.
    private static func friendly(_ message: String?) -> String {
        guard let message, !message.isEmpty else { return "Codex didn't report usage" }
        if message.localizedCaseInsensitiveContains("auth") || message.localizedCaseInsensitiveContains("login") {
            return "Sign in to Codex to see usage"
        }
        if message.localizedCaseInsensitiveContains("method not found") || message.localizedCaseInsensitiveContains("unknown variant") {
            return "This Codex version can't report usage: update Codex"
        }
        return "Codex didn't report usage"
    }

    /// Parses `account/rateLimits/read` and `account/usage/read` (schemas:
    /// `codex app-server generate-json-schema`, Codex 0.178.0:
    /// `GetAccountRateLimitsResponse`, `GetAccountTokenUsageResponse`).
    static func parse(rateLimits result: [String: Any], usage: [String: Any]?) -> AIAgentUsage {
        // The multi-bucket view keyed by limit id ("codex" is the account's
        // own); `rateLimits` mirrors the single historical bucket.
        let byID = result["rateLimitsByLimitId"] as? [String: Any]
        let limits = byID?["codex"] as? [String: Any] ?? result["rateLimits"] as? [String: Any] ?? [:]
        var windows: [AIAgentUsage.Window] = []
        for key in ["primary", "secondary"] {
            guard let window = limits[key] as? [String: Any],
                  let used = (window["usedPercent"] as? NSNumber)?.doubleValue, used.isFinite else { continue }
            let minutes = (window["windowDurationMins"] as? NSNumber)?.intValue
            let resets = parseResetDate(window["resetsAt"])
            // A window whose reset has passed reports the previous period.
            if let resets, resets <= Date() { continue }
            windows.append(.init(label: windowLabel(minutes), usedPercent: min(100, max(0, used)), resetsAt: resets, minutes: minutes))
        }
        // Windows are told apart by length, not slot: shortest first.
        windows.sort { ($0.minutes ?? .max) < ($1.minutes ?? .max) }

        var notes: [String] = []
        // Business plans can report a spend-control allowance instead of
        // windows: the share left of the member's own limit.
        if windows.isEmpty, let individual = limits["individualLimit"] as? [String: Any],
           (individual["limit"] as? String)?.lowercased() != "unlimited",
           let remaining = (individual["remainingPercent"] as? NSNumber)?.doubleValue {
            windows.append(.init(label: "Spend limit", usedPercent: min(100, max(0, 100 - remaining)),
                                 resetsAt: parseResetDate(individual["resetsAt"])))
        }
        if let credits = limits["credits"] as? [String: Any] {
            if credits["unlimited"] as? Bool == true {
                notes.append("Unlimited credits")
            } else if let balance = credits["balance"] as? String, credits["hasCredits"] as? Bool == true {
                notes.append("Credits: \(balance)")
            }
        }
        if let resets = result["rateLimitResetCredits"] as? [String: Any],
           let available = (resets["availableCount"] as? NSNumber)?.intValue, available > 0 {
            notes.append(available == 1 ? "1 limit reset available" : "\(available) limit resets available")
        }

        let reached = limits["rateLimitReachedType"].map { !($0 is NSNull) } ?? false
            || limits["spendControlReached"] as? Bool == true
            || result["ordinaryUsageAllowed"] as? Bool == false

        let summary = usage?["summary"] as? [String: Any]
        let lifetime = (summary?["lifetimeTokens"] as? NSNumber)?.intValue
        let days = (usage?["dailyUsageBuckets"] as? [[String: Any]] ?? []).compactMap { bucket -> AIAgentUsage.AccountDay? in
            guard let day = bucket["startDate"] as? String, let tokens = (bucket["tokens"] as? NSNumber)?.intValue else { return nil }
            return AIAgentUsage.AccountDay(day: String(day.prefix(10)), tokens: max(0, tokens))
        }.sorted { $0.day < $1.day }
        return AIAgentUsage(
            plan: (limits["planType"] as? String).flatMap(planName),
            windows: windows,
            limitReached: reached,
            notes: notes,
            lifetimeTokens: lifetime,
            source: "Codex app-server",
            freshness: .live,
            accountDays: Array(days.suffix(14)),
            peakDailyTokens: (summary?["peakDailyTokens"] as? NSNumber)?.intValue
        )
    }

    /// Limits Codex wrote into its newest session log, for when the
    /// app-server can't be asked (offline, or it failed). Windows past their
    /// reset are dropped: they describe a period that has ended.
    static func usage(fromLog reading: AgentLogLimits, now: Date = Date()) -> AIAgentUsage? {
        let windows = reading.windows.compactMap { window -> AIAgentUsage.Window? in
            if let resets = window.resetsAt, resets <= now { return nil }
            return .init(label: windowLabel(window.minutes), usedPercent: window.usedPercent,
                         resetsAt: window.resetsAt, minutes: window.minutes)
        }
        guard !windows.isEmpty else { return nil }
        return AIAgentUsage(plan: reading.plan.flatMap(planName), windows: windows, limitReached: reading.limitReached,
                            source: "Codex session log", asOf: reading.observedAt, freshness: .sessionLog)
    }

    static func windowLabel(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "Limit" }
        switch minutes {
        case 10_080: return "Weekly"
        case 1_440: return "Daily"
        case 43_200, 43_800, 44_640: return "Monthly"
        default:
            if minutes % 1_440 == 0 { return "\(minutes / 1_440)-day" }
            if minutes % 60 == 0 { return "\(minutes / 60)-hour" }
            return "\(minutes)-min"
        }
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

    /// `PlanType` from the app-server schema; nil for "unknown".
    static func planName(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "", "unknown": nil
        case "go": "Go"
        case "plus": "Plus"
        case "pro": "Pro"
        case "prolite": "Pro Lite"
        case "promax": "Pro Max"
        case "team": "Team"
        case "business", "self_serve_business_prolite", "self_serve_business_usage_based": "Business"
        case "enterprise", "ent26", "enterprise_cbp_automation", "enterprise_cbp_usage_based", "hc_consumption", "law", "finserv":
            "Enterprise"
        case "edu", "edu_plus", "edu_pro": "Edu"
        case "sci", "sci_plus": "Science"
        case "free": "Free"
        default: raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
