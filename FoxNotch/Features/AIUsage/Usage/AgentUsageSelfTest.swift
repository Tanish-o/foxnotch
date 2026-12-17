#if DEBUG
import Foundation

/// Checks for the local usage readers, the archive and the pricing, with
/// fixtures in each agent's real format (field names verified against
/// Claude Code 2.1.351, Codex 0.178.0, Gemini CLI 0.74.0 and OpenCode
/// 1.19.6). Foundation only. Run: `FoxNotch --test-ai-usage`.
/// Uses a scratch folder; never reads or writes the user's logs or archive.
enum AgentUsageSelfTest {
    private(set) static var passes = 0
    private(set) static var failures: [String] = []

    private static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        if condition() { passes += 1 } else { failures.append(name); print("FAIL: \(name)") }
    }

    private static func near(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-9) -> Bool {
        guard let a else { return false }
        return abs(a - b) <= tolerance
    }

    /// Runs every check; returns true when all passed.
    @discardableResult
    static func runAll() -> Bool {
        passes = 0
        failures = []
        claudeParsing()
        codexParsing()
        geminiParsing()
        pricing()
        claudeLimits()
        archive()
        print("AI usage self-test: \(passes) passed, \(failures.count) failed")
        return failures.isEmpty
    }

    // MARK: Fixtures

    static let claudeLines: [String] = [
        // One response written as two lines (two content blocks): counted once.
        #"{"type":"assistant","sessionId":"s1","cwd":"/Users/me/Code/foxnotch","timestamp":"2026-12-17T10:15:36.840Z","requestId":"req_1","isSidechain":false,"message":{"id":"msg_1","model":"claude-opus-5-5","content":[{"type":"text","text":"PRIVATE REPLY"}],"usage":{"input_tokens":2,"cache_creation_input_tokens":23750,"cache_read_input_tokens":59384,"output_tokens":194,"output_tokens_details":{"thinking_tokens":12},"server_tool_use":{"web_search_requests":0},"cache_creation":{"ephemeral_1h_input_tokens":23750,"ephemeral_5m_input_tokens":0},"inference_geo":"global","speed":"standard"}}}"#,
        #"{"type":"assistant","sessionId":"s1","cwd":"/Users/me/Code/foxnotch","timestamp":"2026-12-17T10:15:37.846Z","requestId":"req_1","message":{"id":"msg_1","model":"claude-opus-5-5","content":[{"type":"tool_use","name":"Bash","input":{"command":"secret"}}],"usage":{"input_tokens":2,"cache_creation_input_tokens":23750,"cache_read_input_tokens":59384,"output_tokens":194,"cache_creation":{"ephemeral_1h_input_tokens":23750,"ephemeral_5m_input_tokens":0}}}}"#,
        // A user line with "usage" in its text: not a response.
        #"{"type":"user","sessionId":"s1","message":{"role":"user","content":"what is \"usage\"?"}}"#,
        // Claude Code's own placeholder: not an API call.
        #"{"type":"assistant","sessionId":"s1","timestamp":"2026-12-17T10:16:00Z","requestId":"req_x","message":{"id":"msg_x","model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}"#,
        // Fast mode, US-only, 5-minute cache, a web search, in a worktree.
        #"{"type":"assistant","sessionId":"s1","cwd":"/Users/me/Code/foxnotch/.claude/worktrees/x","timestamp":"2026-12-17T11:00:00Z","requestId":"req_2","message":{"id":"msg_2","model":"claude-opus-5-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":2000,"cache_read_input_tokens":10000,"output_tokens":500,"speed":"fast","inference_geo":"us","server_tool_use":{"web_search_requests":2}}}}"#,
    ]

    static let codexLines: [String] = [
        #"{"timestamp":"2026-12-17T09:00:00.000Z","type":"session_meta","payload":{"id":"thread-1","cwd":"/Users/me/Code/app","source":"cli"}}"#,
        #"{"timestamp":"2026-12-17T09:00:01.000Z","type":"turn_context","payload":{"model":"gpt-6.2-sol","cwd":"/Users/me/Code/app"}}"#,
        #"{"timestamp":"2026-12-17T09:00:05.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":400,"output_tokens":300,"reasoning_output_tokens":100,"total_tokens":1300},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":400,"output_tokens":300,"reasoning_output_tokens":100,"total_tokens":1300}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":12.5,"window_minutes":300,"resets_at":1797520000},"secondary":{"used_percent":40,"window_minutes":10080,"resets_at":1797900000},"plan_type":"plus"}}}"#,
        // Limits changed, totals didn't: no new usage.
        #"{"timestamp":"2026-12-17T09:00:06.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":400,"output_tokens":300,"reasoning_output_tokens":100,"total_tokens":1300}},"rate_limits":{"primary":{"used_percent":13,"window_minutes":300,"resets_at":1797520000}}}}"#,
        // A model's own allowance: not the account's.
        #"{"timestamp":"2026-12-17T09:00:07.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"gpt-6.2-astra","primary":{"used_percent":99,"window_minutes":300}}}}"#,
        // Next response: the total grew; no last_token_usage, so a delta.
        #"{"timestamp":"2026-12-17T09:01:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":3000,"cached_input_tokens":2000,"output_tokens":500,"reasoning_output_tokens":150,"total_tokens":3500}}}}"#,
        #"{"timestamp":"2026-12-17T09:01:01.000Z","type":"response_item","payload":{"type":"message","content":[{"type":"output_text","text":"PRIVATE token_count"}]}}"#,
    ]

    static let geminiLines: [String] = [
        #"{"sessionId":"g-1","projectHash":"abc","startTime":"2026-12-17T08:00:00.000Z","directories":["/Users/me/Code/site"]}"#,
        #"{"id":"u1","timestamp":"2026-12-17T08:00:01.000Z","type":"user","content":[{"text":"PRIVATE PROMPT"}]}"#,
        // Written first without tokens, then again with them.
        #"{"id":"m1","timestamp":"2026-12-17T08:00:03.000Z","type":"gemini","content":"PRIVATE","model":"gemini-3-pro"}"#,
        #"{"id":"m1","timestamp":"2026-12-17T08:00:03.000Z","type":"gemini","content":"PRIVATE","model":"gemini-3-pro","tokens":{"input":5000,"output":200,"cached":3000,"thoughts":50,"tool":10,"total":5260}}"#,
        #"{"$set":{"lastUpdated":"2026-12-17T08:00:04.000Z"}}"#,
    ]

    private static func data(_ line: String) -> Data { Data(line.utf8) }

    private static func parseAll(_ source: AgentUsageSource, _ lines: [String]) -> (records: [AgentUsageRecord], limits: [AgentLogLimits]) {
        var state = AgentLogParserState()
        var records: [AgentUsageRecord] = []
        var limits: [AgentLogLimits] = []
        for line in lines {
            for event in AgentLogParser.parse(source, line: data(line), state: &state, now: Date(timeIntervalSince1970: 0)) {
                switch event {
                case .usage(let record): records.append(record)
                case .limits(let reading): limits.append(reading)
                }
            }
        }
        return (records, limits)
    }

    // MARK: Checks

    static func claudeParsing() {
        let (records, limits) = parseAll(.claude, claudeLines)
        check(limits.isEmpty, "claude: no limits from transcripts")
        check(records.count == 3, "claude: assistant lines only, synthetic skipped (got \(records.count))")
        check(Set(records.map(\.key)).count == 2, "claude: duplicate lines share one key")
        let first = records[0]
        check(first.key == "claude:msg_1:req_1", "claude: key is message id + request id")
        check(first.model == "claude-opus-5-5", "claude: model")
        check(first.project == "foxnotch", "claude: project is the folder name only")
        check(first.session == "s1", "claude: session")
        check(first.tokens.input == 2 && first.tokens.output == 194 && first.tokens.cacheRead == 59_384,
              "claude: input / output / cache read")
        check(first.tokens.cacheWriteLong == 23_750 && first.tokens.cacheWrite == 0, "claude: 1-hour cache write split")
        check(first.tokens.reasoning == 12, "claude: thinking tokens kept as reasoning")
        check(first.tokens.total == 2 + 194 + 59_384 + 23_750, "claude: total counts each token once")
        check(!first.fast && !first.usOnly, "claude: standard speed, global")
        let fast = records[2]
        check(fast.fast && fast.usOnly && fast.webSearches == 2, "claude: fast, US-only and web searches read")
        check(fast.tokens.cacheWrite == 2000 && fast.tokens.cacheWriteLong == 0, "claude: cache write without split is 5-minute")
        check(fast.project == "foxnotch", "claude: worktree belongs to its repository")
        let date = AgentLogValue.isoDate("2026-12-17T10:15:36.840Z")
        check(date != nil && first.date == date, "claude: timestamp with milliseconds")
    }

    static func codexParsing() {
        let (records, limits) = parseAll(.codex, codexLines)
        check(records.count == 2, "codex: one record per response from running totals (got \(records.count))")
        if records.count == 2 {
            let first = records[0]
            check(first.tokens.input == 600 && first.tokens.cacheRead == 400 && first.tokens.output == 300,
                  "codex: cached input separated from input")
            check(first.tokens.reasoning == 100 && first.tokens.total == 1300, "codex: reasoning inside output")
            check(first.model == "gpt-6.2-sol" && first.project == "app" && first.session == "thread-1",
                  "codex: model, project, session from context lines")
            let second = records[1]
            check(second.tokens.input == 400 && second.tokens.cacheRead == 1600 && second.tokens.output == 200,
                  "codex: delta between running totals")
        }
        check(limits.count == 2, "codex: main-bucket limit readings only (got \(limits.count))")
        if let reading = limits.first {
            check(reading.windows.count == 2 && reading.windows[0].minutes == 300 && reading.windows[1].minutes == 10_080,
                  "codex: windows sorted by length")
            check(reading.windows[0].usedPercent == 12.5, "codex: used percent")
            check(reading.windows[0].resetsAt == Date(timeIntervalSince1970: 1_797_520_000), "codex: reset time (Unix seconds)")
            check(reading.plan == "plus", "codex: plan")
        }
        // A newer log with per-response records ignores running totals.
        var state = AgentLogParserState()
        let record = #"{"timestamp":"2026-12-17T10:00:00Z","type":"token_usage_record","payload":{"response_id":"resp_9","usage":{"input_tokens":100,"cached_input_tokens":20,"output_tokens":10}}}"#
        let events = AgentLogParser.parse(.codex, line: data(record), state: &state)
        check(events.count == 1 && state.sawUsageRecords, "codex: usage record read")
        if case .usage(let usage)? = events.first { check(usage.key == "codex:resp_9", "codex: record keyed by response id") }
        let total = AgentLogParser.parse(.codex, line: data(codexLines[2]), state: &state)
        check(!total.contains { if case .usage = $0 { true } else { false } }, "codex: totals ignored once records exist")
    }

    static func geminiParsing() {
        let (records, _) = parseAll(.gemini, geminiLines)
        check(records.count == 1, "gemini: one record, only with tokens (got \(records.count))")
        if let record = records.first {
            check(record.key == "gemini:g-1:m1", "gemini: keyed by session and message")
            check(record.tokens.input == 2010 && record.tokens.cacheRead == 3000, "gemini: cached part of the prompt split off")
            check(record.tokens.output == 250 && record.tokens.reasoning == 50, "gemini: thoughts counted as output")
            check(record.tokens.total == 5260, "gemini: total matches Gemini's own total")
            check(record.project == "site" && record.model == "gemini-3-pro", "gemini: project and model")
        }
        let document = #"{"sessionId":"g-2","messages":[{"id":"a","type":"gemini","timestamp":"2026-12-16T08:00:00Z","model":"gemini-3-flash","tokens":{"input":100,"output":10,"cached":0,"thoughts":0,"tool":0,"total":110}}]}"#
        let old = AgentLogParser.geminiDocument(data(document))
        check(old.count == 1 && old.first?.key == "gemini:g-2:a", "gemini: older whole-document sessions")
    }

    static func pricing() {
        check(AgentPricing.claudeRate("claude-opus-5-5")?.input == 4, "pricing: exact id")
        check(AgentPricing.claudeRate("claude-sonnet-4-5-20250929")?.input == 3, "pricing: dated snapshot")
        check(AgentPricing.claudeRate("us.anthropic.claude-opus-4-6-v1:0")?.input == 5, "pricing: Bedrock-style id")
        check(AgentPricing.claudeRate("claude-opus-4-8[1m]")?.input == 5, "pricing: context suffix")
        check(AgentPricing.claudeRate("claude-opus-4-9") == nil, "pricing: an unknown newer model has no price")
        check(AgentPricing.claudeRate("gpt-6.2-sol") == nil, "pricing: not Claude")

        func record(_ model: String, _ tokens: AgentTokens, fast: Bool = false, us: Bool = false, searches: Int = 0) -> AgentUsageRecord {
            AgentUsageRecord(source: .claude, key: "k", date: Date(), model: model, project: "", session: "",
                             tokens: tokens, fast: fast, usOnly: us, webSearches: searches)
        }
        // Opus 5.5: 1M input $4, 1M output $20, 1M cache read $0.20,
        // 1M 5-min write $5, 1M 1-hour write $8.
        let million = 1_000_000
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(input: million))), 4), "pricing: input")
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(output: million))), 20), "pricing: output")
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(cacheRead: million))), 0.2), "pricing: cache read (0.05x)")
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(cacheWrite: million))), 5), "pricing: 5-minute write (1.25x)")
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(cacheWriteLong: million))), 8), "pricing: 1-hour write (2x)")
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(input: million, output: million), fast: true)), 48),
              "pricing: fast mode $8 / $40")
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(input: million), us: true)), 4.4), "pricing: US-only 1.1x")
        check(near(AgentPricing.cost(record("claude-opus-4-5", AgentTokens(input: million), us: true)), 5), "pricing: no geo premium before 4.6")
        check(near(AgentPricing.cost(record("claude-opus-5-5", AgentTokens(), searches: 3)), 0.03), "pricing: web search $10 / 1,000")
        check(near(AgentPricing.cost(record("claude-haiku-5-5", AgentTokens(input: 50_000, output: million))), 0.505),
              "pricing: Haiku 5.5 short prompt")
        check(near(AgentPricing.cost(record("claude-haiku-5-5", AgentTokens(input: 200_000))), 0.1),
              "pricing: Haiku 5.5 long prompt rate")
        var codex = record("gpt-6.2-sol", AgentTokens(input: 10))
        codex.source = .codex
        check(AgentPricing.cost(codex) == nil, "pricing: Codex has no verified price")
        var opencode = codex
        opencode.source = .opencode
        opencode.reportedCostUSD = 0.42
        check(AgentPricing.cost(opencode) == 0.42, "pricing: OpenCode's own figure")
    }

    static func claudeLimits() {
        // Captured from Claude Code 2.1.351, signed out.
        let signedOut = #"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"session":{"total_cost_usd":0,"total_api_duration_ms":0,"total_duration_ms":196,"total_lines_added":0,"total_lines_removed":0,"model_usage":{}},"subscription_type":null,"rate_limits_available":false,"rate_limits":null,"behaviors":null}}}"#
        let observed = AgentLogValue.isoDate("2026-12-17T12:00:00Z")!
        if let response = ClaudeUsageClient.usageResponse(data(signedOut)), let report = try? ClaudeUsageClient.parse(response, observed: observed) {
            check(!report.available && report.windows.isEmpty && report.plan == nil, "claude limits: signed out reports none")
        } else {
            check(false, "claude limits: real response recognised")
        }
        let initialize = #"{"type":"control_response","response":{"subtype":"success","request_id":"initialize","response":{"commands":[]}}}"#
        check(ClaudeUsageClient.usageResponse(data(initialize)) == nil, "claude limits: initialize answer is not the usage answer")
        let signedIn = #"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":{"subscription_type":"max","rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":37.5,"resets_at":"2026-12-17T14:00:00Z"},"seven_day":{"utilization":81,"resets_at":"2026-12-20T00:00:00Z"},"seven_day_opus":{"utilization":10,"resets_at":"2026-12-17T11:00:00Z"},"seven_day_cowork":{"utilization":5,"resets_at":null}}}}}"#
        if let response = ClaudeUsageClient.usageResponse(data(signedIn)), let report = try? ClaudeUsageClient.parse(response, observed: observed) {
            check(report.available && report.plan == "Max", "claude limits: plan")
            check(report.windows.map(\.label) == ["Session", "Weekly"], "claude limits: known windows, expired one dropped, internal ones left out")
            check(report.windows.first?.usedPercent == 37.5, "claude limits: utilization is a percentage")
        } else {
            check(false, "claude limits: signed-in response parsed")
        }
        let outdated: [String: Any] = ["subtype": "error", "request_id": "usage", "error": "Unknown control request subtype: get_usage"]
        check((try? ClaudeUsageClient.parse(outdated, observed: observed)) == nil, "claude limits: error answer throws")
        do {
            _ = try ClaudeUsageClient.parse(outdated, observed: observed)
        } catch let failure as ClaudeUsageClient.Failure {
            check(failure == .outdated, "claude limits: unknown request means an outdated Claude Code")
        } catch {
            check(false, "claude limits: typed failure")
        }
    }

    static func archive() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("foxnotch-usage-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let claudeDir = root.appendingPathComponent("claude/projects/-Users-me-Code-foxnotch")
        let codexDir = root.appendingPathComponent("codex/sessions/2026/12/17")
        let geminiDir = root.appendingPathComponent("gemini/tmp/abc/chats")
        for dir in [claudeDir, codexDir, geminiDir] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let claudeFile = claudeDir.appendingPathComponent("s1.jsonl")
        let codexFile = codexDir.appendingPathComponent("rollout-2026-12-17T09-00-00-thread-1.jsonl")
        let geminiFile = geminiDir.appendingPathComponent("session-2026-12-17T08-00-g-1.jsonl")
        func write(_ lines: [String], to url: URL, append: Bool = false, trailingNewline: Bool = true) {
            var text = lines.joined(separator: "\n")
            if trailingNewline { text += "\n" }
            if append, let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(text.utf8))
                try? handle.close()
            } else {
                try? Data(text.utf8).write(to: url)
            }
        }
        // Claude: the first line only, then the rest appended later.
        write(Array(claudeLines.prefix(1)), to: claudeFile)
        write(codexLines, to: codexFile)
        // Gemini: the last line is still being written (no newline yet).
        write(Array(geminiLines.prefix(3)), to: geminiFile)
        write([String(geminiLines[3].prefix(40))], to: geminiFile, append: true, trailingNewline: false)

        let locations = AgentUsageArchive.Locations(
            claudeProjects: [root.appendingPathComponent("claude/projects")],
            codexSessions: [root.appendingPathComponent("codex/sessions")],
            geminiTemp: [root.appendingPathComponent("gemini/tmp")]
        )
        let now = AgentLogValue.isoDate("2026-12-17T12:00:00Z")!
        let store = root.appendingPathComponent("store")
        var archive = AgentUsageArchive(directory: store, locations: locations)
        let first = archive.scan([.claude, .codex, .gemini], now: now)
        check(first.newRecords == 3, "archive: first scan (got \(first.newRecords))")
        check(archive.summary(.gemini, now: now) == nil, "archive: a half-written line isn't read")

        // Append the rest; a second scan reads only what's new.
        write(Array(claudeLines.dropFirst()), to: claudeFile, append: true)
        if let handle = try? FileHandle(forWritingTo: geminiFile) {
            // Finish the half-written line.
            handle.seekToEndOfFile()
            handle.write(Data((String(geminiLines[3].dropFirst(40)) + "\n" + geminiLines[4] + "\n").utf8))
            try? handle.close()
        }
        let second = archive.scan([.claude, .codex, .gemini], now: now)
        check(second.newRecords == 2, "archive: appended lines only, duplicates counted once (got \(second.newRecords))")
        let third = archive.scan([.claude, .codex, .gemini], now: now)
        check(third.newRecords == 0 && third.filesRead == 0, "archive: unchanged logs aren't read again")

        // Survives a restart.
        archive = AgentUsageArchive(directory: store, locations: locations)
        let claude = archive.summary(.claude, now: now)
        check(claude != nil, "archive: history persists")
        if let claude {
            check(claude.today.requests == 2, "archive: Claude responses today (got \(claude.today.requests))")
            check(claude.today.tokens.total == (2 + 194 + 59_384 + 23_750) + (1000 + 500 + 10_000 + 2000), "archive: Claude tokens today")
            check(claude.today.unpricedTokens == 0 && claude.today.costUSD > 0, "archive: Claude priced")
            check(claude.models.first?.name == "claude-opus-5-5", "archive: by model")
            check(claude.projects.first?.name == "foxnotch", "archive: by project")
            check(claude.days.count == 7 && claude.days.last?.day == "2026-12-17", "archive: 7 days, oldest first")
            check(claude.week == claude.today && claude.month == claude.today, "archive: week and month include today")
        }
        let codex = archive.summary(.codex, now: now)
        check(codex?.today.tokens.total == 3500, "archive: Codex tokens today")
        check(codex?.today.isUnpriced == true, "archive: Codex marked unpriced, not $0")
        check(archive.latestLimits(.codex)?.windows.first?.usedPercent == 13, "archive: newest Codex limit reading kept")
        check(archive.summary(.gemini, now: now)?.today.tokens.total == 5260, "archive: Gemini after the line was finished")

        // A replaced log (rewritten from scratch) isn't double counted.
        try? FileManager.default.removeItem(at: claudeFile)
        write(claudeLines, to: claudeFile)
        let replaced = archive.scan([.claude], now: now)
        check(replaced.newRecords == 0, "archive: a rewritten log counts nothing twice")

        // Old usage outside the retention period is ignored.
        var old = AgentLogParserState()
        let oldLine = claudeLines[4].replacingOccurrences(of: "2026-12-17T11:00:00Z", with: "2026-08-01T11:00:00Z")
            .replacingOccurrences(of: "msg_2", with: "msg_old")
        if case .usage(let record)? = AgentLogParser.parse(.claude, line: data(oldLine), state: &old).first {
            let result = archive.scan([], extra: [record], now: now)
            check(result.newRecords == 0, "archive: older than the retention period")
        }
        archive.clear()
        check(archive.summary(.claude, now: now) == nil, "archive: cleared")
    }
}
#endif
