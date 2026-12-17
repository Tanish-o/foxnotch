import Foundation

/// Per-file context carried from line to line, saved with the file's read
/// position so a later read can continue where the last one stopped.
struct AgentLogParserState: Codable, Equatable, Sendable {
    var session = ""
    var project = ""
    var model = ""
    /// Codex: newer logs write one usage record per response; older ones
    /// only running totals, used until a record appears.
    var sawUsageRecords = false
    var lastTotal: AgentTokens?
    /// Codex: the first metadata line describes the log's own thread; later
    /// ones are history copied from another thread.
    var headerRead = false
}

/// Turns one line of an agent's own log into usage records and limit
/// readings. Each agent has its own format and its own reader; nothing is
/// forced into one shape until the record is built.
///
/// Privacy: lines are filtered by bytes first, and from a decoded line only
/// counters, the model name, times, ids and the project folder's last
/// component are read. Prompts, replies, tool input and output are never
/// read into anything, kept or logged.
enum AgentLogParser {
    static func parse(_ source: AgentUsageSource, line: Data, state: inout AgentLogParserState, now: Date = Date()) -> [AgentLogEvent] {
        switch source {
        case .claude: claude(line, state: &state, now: now)
        case .codex: codex(line, state: &state, now: now)
        case .gemini: gemini(line, state: &state, now: now)
        case .opencode: []
        }
    }

    // MARK: Claude Code

    /// `~/.claude/projects/<project>/<session>.jsonl`. Each assistant line
    /// carries the response's `message.usage`; a response written as
    /// several lines (one per content block) repeats the same usage, so the
    /// record's key is the message id plus the request id.
    static func claude(_ line: Data, state: inout AgentLogParserState, now: Date) -> [AgentLogEvent] {
        guard AgentLogValue.contains(line, "\"type\":\"assistant\""), AgentLogValue.contains(line, "\"usage\""),
              let json = AgentLogValue.object(line), json["type"] as? String == "assistant",
              let message = json["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any]
        else { return [] }
        let model = message["model"] as? String ?? ""
        // "<synthetic>" and similar are Claude Code's own placeholders, not API calls.
        guard !model.hasPrefix("<") else { return [] }
        if let session = json["sessionId"] as? String, !session.isEmpty { state.session = session }
        if let cwd = json["cwd"] as? String, !cwd.isEmpty { state.project = AgentLogValue.projectName(cwd) }
        if !model.isEmpty { state.model = model }

        var tokens = AgentTokens()
        tokens.input = AgentLogValue.int(usage["input_tokens"])
        tokens.output = AgentLogValue.int(usage["output_tokens"])
        tokens.cacheRead = AgentLogValue.int(usage["cache_read_input_tokens"])
        let written = AgentLogValue.int(usage["cache_creation_input_tokens"])
        if let creation = usage["cache_creation"] as? [String: Any] {
            let long = min(written, AgentLogValue.int(creation["ephemeral_1h_input_tokens"]))
            tokens.cacheWriteLong = long
            tokens.cacheWrite = written - long
        } else {
            tokens.cacheWrite = written
        }
        tokens.reasoning = min(tokens.output, AgentLogValue.int((usage["output_tokens_details"] as? [String: Any])?["thinking_tokens"]))
        guard !tokens.isEmpty else { return [] }

        let date = AgentLogValue.date(json["timestamp"]) ?? now
        let messageID = message["id"] as? String ?? ""
        let requestID = json["requestId"] as? String ?? ""
        let key = messageID.isEmpty
            ? "claude:\(state.session):\(date.timeIntervalSince1970)"
            : "claude:\(messageID):\(requestID)"
        let webSearches = AgentLogValue.int((usage["server_tool_use"] as? [String: Any])?["web_search_requests"])
        return [.usage(AgentUsageRecord(
            source: .claude, key: key, date: date, model: model.isEmpty ? state.model : model,
            project: state.project, session: state.session, tokens: tokens,
            fast: (usage["speed"] as? String) == "fast",
            usOnly: (usage["inference_geo"] as? String) == "us",
            webSearches: webSearches
        ))]
    }

    // MARK: Codex

    /// `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`: session metadata,
    /// turn context (model, folder), per-response usage records or running
    /// totals, and the account's current limits (`token_count`).
    static func codex(_ line: Data, state: inout AgentLogParserState, now: Date) -> [AgentLogEvent] {
        let interesting = AgentLogValue.contains(line, "\"session_meta\"")
            || AgentLogValue.contains(line, "\"turn_context\"")
            || AgentLogValue.contains(line, "\"token_usage_record\"")
            || AgentLogValue.contains(line, "\"token_count\"")
        guard interesting, let json = AgentLogValue.object(line),
              let payload = json["payload"] as? [String: Any] else { return [] }
        let date = AgentLogValue.date(json["timestamp"]) ?? now
        switch json["type"] as? String {
        case "session_meta":
            guard !state.headerRead else { return [] }
            state.headerRead = true
            if let id = payload["id"] as? String, !id.isEmpty { state.session = id }
            if let cwd = payload["cwd"] as? String { state.project = AgentLogValue.projectName(cwd) }
            return []
        case "turn_context":
            if let model = payload["model"] as? String, !model.isEmpty { state.model = model }
            if let cwd = payload["cwd"] as? String, !cwd.isEmpty { state.project = AgentLogValue.projectName(cwd) }
            return []
        case "token_usage_record":
            guard let usage = payload["usage"] as? [String: Any] else { return [] }
            state.sawUsageRecords = true
            let tokens = codexTokens(usage)
            guard !tokens.isEmpty else { return [] }
            let response = payload["response_id"] as? String ?? ""
            let key = response.isEmpty ? "codex:\(state.session):\(date.timeIntervalSince1970)" : "codex:\(response)"
            return [.usage(codexRecord(tokens, key: key, date: date, state: state))]
        case "event_msg":
            guard payload["type"] as? String == "token_count" else { return [] }
            var events: [AgentLogEvent] = []
            if let limits = payload["rate_limits"] as? [String: Any], isMainCodexBucket(limits) {
                let windows = codexWindows(limits, observed: date)
                if !windows.isEmpty {
                    let reached = limits["rate_limit_reached_type"].map { !($0 is NSNull) } ?? false
                    events.append(.limits(AgentLogLimits(windows: windows, plan: limits["plan_type"] as? String,
                                                         limitReached: reached, observedAt: date)))
                }
            }
            // Running totals repeat when only the limits changed: a
            // response is what the total grew by since the last reading.
            if !state.sawUsageRecords, let info = payload["info"] as? [String: Any],
               let totalUsage = info["total_token_usage"] as? [String: Any] {
                let total = codexTokens(totalUsage)
                if total.total > (state.lastTotal?.total ?? 0) {
                    let delta: AgentTokens
                    if let last = info["last_token_usage"] as? [String: Any] {
                        delta = codexTokens(last)
                    } else {
                        let previous = state.lastTotal ?? AgentTokens()
                        delta = AgentTokens(input: max(0, total.input - previous.input),
                                            output: max(0, total.output - previous.output),
                                            cacheRead: max(0, total.cacheRead - previous.cacheRead),
                                            cacheWrite: max(0, total.cacheWrite - previous.cacheWrite),
                                            reasoning: max(0, total.reasoning - previous.reasoning))
                    }
                    if !delta.isEmpty {
                        events.append(.usage(codexRecord(delta, key: "codex:\(state.session):total:\(total.total)",
                                                         date: date, state: state)))
                    }
                }
                if total.total >= (state.lastTotal?.total ?? 0) { state.lastTotal = total }
            }
            return events
        default:
            return []
        }
    }

    /// Codex counts cached input inside `input_tokens`, and reasoning inside
    /// `output_tokens`.
    static func codexTokens(_ usage: [String: Any]) -> AgentTokens {
        let input = AgentLogValue.int(usage["input_tokens"])
        let cached = min(input, AgentLogValue.int(usage["cached_input_tokens"]))
        let written = min(input - cached, AgentLogValue.int(usage["cache_write_input_tokens"]))
        let output = AgentLogValue.int(usage["output_tokens"])
        return AgentTokens(input: input - cached - written, output: output, cacheRead: cached, cacheWrite: written,
                           reasoning: min(output, AgentLogValue.int(usage["reasoning_output_tokens"])))
    }

    private static func codexRecord(_ tokens: AgentTokens, key: String, date: Date, state: AgentLogParserState) -> AgentUsageRecord {
        AgentUsageRecord(source: .codex, key: key, date: date, model: state.model, project: state.project,
                         session: state.session, tokens: tokens)
    }

    /// Codex logs one reading per allowance: the main one ("codex", or
    /// unnamed in older logs) and one for each model with its own. Only the
    /// main one stands for the account.
    static func isMainCodexBucket(_ limits: [String: Any]) -> Bool {
        let id = (limits["limit_id"] as? String ?? "").lowercased()
        return id.isEmpty || id == "codex"
    }

    /// Windows are told apart by their length, not their slot: an account
    /// can report only a weekly window, in either slot.
    static func codexWindows(_ limits: [String: Any], observed: Date) -> [AgentLogLimitWindow] {
        var windows: [AgentLogLimitWindow] = []
        for slot in ["primary", "secondary"] {
            guard let window = limits[slot] as? [String: Any],
                  let used = AgentLogValue.double(window["used_percent"]) else { continue }
            var resets = AgentLogValue.unixDate(window["resets_at"])
            if resets == nil, let delay = AgentLogValue.double(window["resets_in_seconds"]) {
                resets = observed.addingTimeInterval(max(0, delay))
            }
            let minutes = (window["window_minutes"] as? NSNumber)?.intValue
            windows.append(AgentLogLimitWindow(minutes: minutes, usedPercent: min(100, max(0, used)), resetsAt: resets))
        }
        return windows.sorted { ($0.minutes ?? .max) < ($1.minutes ?? .max) }
    }

    // MARK: Gemini CLI

    /// `~/.gemini/tmp/<project>/chats/session-*.jsonl` (Gemini CLI 0.7x):
    /// a metadata line, then message records. A reply is written again
    /// once its token counts arrive, so only records with `tokens` count,
    /// keyed by session and message id.
    static func gemini(_ line: Data, state: inout AgentLogParserState, now: Date) -> [AgentLogEvent] {
        let isMetadata = AgentLogValue.contains(line, "\"sessionId\"") && !AgentLogValue.contains(line, "\"type\":\"gemini\"")
        guard isMetadata || (AgentLogValue.contains(line, "\"type\":\"gemini\"") && AgentLogValue.contains(line, "\"tokens\"")),
              let json = AgentLogValue.object(line) else { return [] }
        if isMetadata {
            geminiMetadata(json, state: &state)
            return []
        }
        return geminiMessage(json, state: &state, now: now).map { [.usage($0)] } ?? []
    }

    static func geminiMetadata(_ json: [String: Any], state: inout AgentLogParserState) {
        if let id = json["sessionId"] as? String, !id.isEmpty { state.session = id }
        if let directories = json["directories"] as? [String], let first = directories.first {
            state.project = AgentLogValue.projectName(first)
        }
    }

    static func geminiMessage(_ message: [String: Any], state: inout AgentLogParserState, now: Date) -> AgentUsageRecord? {
        guard message["type"] as? String == "gemini", let counts = message["tokens"] as? [String: Any] else { return nil }
        let prompt = AgentLogValue.int(counts["input"])
        let cached = min(prompt, AgentLogValue.int(counts["cached"]))
        let thoughts = AgentLogValue.int(counts["thoughts"])
        let tokens = AgentTokens(input: prompt - cached + AgentLogValue.int(counts["tool"]),
                                 output: AgentLogValue.int(counts["output"]) + thoughts,
                                 cacheRead: cached, reasoning: thoughts)
        guard !tokens.isEmpty else { return nil }
        let id = message["id"] as? String ?? ""
        let date = AgentLogValue.date(message["timestamp"]) ?? now
        let model = message["model"] as? String ?? ""
        if !model.isEmpty { state.model = model }
        return AgentUsageRecord(source: .gemini,
                                key: id.isEmpty ? "gemini:\(state.session):\(date.timeIntervalSince1970)" : "gemini:\(state.session):\(id)",
                                date: date, model: model.isEmpty ? state.model : model, project: state.project,
                                session: state.session, tokens: tokens)
    }

    /// Older Gemini CLI versions wrote one JSON document per session
    /// (`session-*.json`) instead of appending lines.
    static func geminiDocument(_ data: Data, now: Date = Date()) -> [AgentUsageRecord] {
        guard let json = AgentLogValue.object(data) else { return [] }
        var state = AgentLogParserState()
        geminiMetadata(json, state: &state)
        let messages = json["messages"] as? [[String: Any]] ?? []
        return messages.compactMap { geminiMessage($0, state: &state, now: now) }
    }
}
