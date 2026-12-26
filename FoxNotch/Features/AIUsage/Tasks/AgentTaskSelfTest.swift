#if DEBUG
import Foundation

/// Fixture checks for the task readers (`AgentTurnParser`, `AgentTurnTracker`,
/// `OpenCodeTurnReader`, `ClaudeSessionRegistry`). Uses a scratch folder
/// only; never the user's logs. Run with `--test-ai-usage`.
enum AgentTaskSelfTest {
    private static var passed = 0
    private static var failed: [String] = []

    private static func check(_ condition: Bool, _ name: String) {
        if condition { passed += 1 } else { failed.append(name) }
    }

    static func runAll() -> Bool {
        passed = 0
        failed = []
        claudeParsing()
        codexParsing()
        cursorParsing()
        tracker()
        registry()
        openCode()
        print("AI task self-test: \(passed) passed, \(failed.count) failed")
        for name in failed { print("  FAILED: \(name)") }
        return failed.isEmpty
    }

    private static func lines(_ text: [String], _ parse: (Data, inout AgentTurnState) -> [AgentTurnEdge]) -> (AgentTurnState, [AgentTurnEdge]) {
        var state = AgentTurnState()
        var edges: [AgentTurnEdge] = []
        for line in text { edges += parse(Data(line.utf8), &state) }
        return (state, edges)
    }

    // MARK: Fixtures (shapes copied from real logs, text replaced)

    static let claudePrompt = #"{"type":"user","message":{"role":"user","content":"Fix the login bug\nand add tests"},"cwd":"/Users/me/Code/shop","sessionId":"s1","timestamp":"2026-12-17T10:00:00.000Z","origin":{"kind":"human"}}"#
    static let claudeToolUse = #"{"type":"assistant","message":{"model":"claude-opus-5-5","id":"m1","stop_reason":"tool_use","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}],"usage":{"input_tokens":3}},"cwd":"/Users/me/Code/shop","timestamp":"2026-12-17T10:00:05.000Z"}"#
    static let claudeToolResult = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]},"timestamp":"2026-12-17T10:00:06.000Z"}"#
    static let claudeEnd = #"{"type":"assistant","message":{"model":"claude-opus-5-5","id":"m2","stop_reason":"end_turn","content":[{"type":"text","text":"Done."}]},"timestamp":"2026-12-17T10:01:00.000Z"}"#
    static let claudeInterrupt = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]},"timestamp":"2026-12-17T10:00:30.000Z"}"#
    static let claudeLimit = #"{"type":"assistant","message":{"model":"<synthetic>","stop_reason":"stop_sequence","content":[{"type":"text","text":"You've hit your limit"}]},"isApiErrorMessage":true,"error":"rate_limit","apiError":"usage_limit_reached","timestamp":"2026-12-17T10:00:40.000Z"}"#
    static let claudeSidechainEnd = #"{"type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-5-5","stop_reason":"end_turn","content":[]},"timestamp":"2026-12-17T10:00:20.000Z"}"#
    static let claudeCommand = #"{"type":"user","message":{"role":"user","content":"<command-name>/clear</command-name>"},"timestamp":"2026-12-17T10:02:00.000Z"}"#
    static let claudeMeta = #"{"type":"user","isMeta":true,"message":{"role":"user","content":"Base directory for this skill"},"timestamp":"2026-12-17T10:00:10.000Z"}"#

    private static func claude(_ text: [String], summaries: Bool = true) -> (AgentTurnState, [AgentTurnEdge]) {
        lines(text) { AgentTurnParser.claude($0, state: &$1, now: Date(), summaries: summaries) }
    }

    private static func claudeParsing() {
        var (state, edges) = claude([claudePrompt, claudeToolUse, claudeToolResult, claudeSidechainEnd, claudeMeta, claudeEnd])
        check(edges.map(\.kind) == [.started, .heartbeat, .heartbeat, .heartbeat, .heartbeat, .completed], "claude: prompt, steps, end_turn")
        check(state.summary == "Fix the login bug" && state.project == "shop" && state.model == "claude-opus-5-5" && state.tool == "Bash",
              "claude: summary, project, model, tool")
        check(!state.open, "claude: closed after end_turn")
        check(edges.first?.time == AgentLogValue.isoDate("2026-12-17T10:00:00.000Z"), "claude: started at the prompt's time")

        (state, edges) = claude([claudePrompt, claudeToolUse, claudeInterrupt])
        check(edges.last?.kind == .interrupted, "claude: interruption")
        (state, edges) = claude([claudePrompt, claudeLimit])
        check(edges.last == AgentTurnEdge(kind: .failed, time: AgentLogValue.isoDate("2026-12-17T10:00:40.000Z")!, detail: "rate_limit"),
              "claude: limit error is a failure")
        (state, edges) = claude([claudeCommand, claudeLimit])
        check(edges.isEmpty, "claude: local command opens nothing; error without a task is ignored")
        (state, edges) = claude([claudePrompt], summaries: false)
        check(state.summary == nil, "claude: no task text when not allowed")
        (state, edges) = claude([claudeToolUse])
        check(edges.map(\.kind) == [.started], "claude: a reply without a seen prompt opens the task")
        (state, edges) = claude([claudeEnd])
        check(edges.isEmpty, "claude: an end without a task is nothing")
        _ = state
    }

    static let codexMeta = #"{"timestamp":"2026-12-17T10:00:00.000Z","type":"session_meta","payload":{"id":"0199aaaa-bbbb-cccc-dddd-eeeeeeeeeeee","cwd":"/Users/me/Code/api"}}"#
    static let codexContext = #"{"timestamp":"2026-12-17T10:00:01.000Z","type":"turn_context","payload":{"cwd":"/Users/me/Code/api","model":"gpt-5.5-codex"}}"#
    static let codexStarted = #"{"timestamp":"2026-12-17T10:00:02.000Z","type":"event_msg","payload":{"type":"task_started","model_context_window":1000}}"#
    static let codexUser = #"{"timestamp":"2026-12-17T10:00:02.100Z","type":"event_msg","payload":{"type":"user_message","message":"Add pagination"}}"#
    static let codexCall = #"{"timestamp":"2026-12-17T10:00:03.000Z","type":"response_item","payload":{"type":"function_call","name":"shell","arguments":"{}"}}"#
    static let codexApproval = #"{"timestamp":"2026-12-17T10:00:04.000Z","type":"event_msg","payload":{"type":"exec_approval_request","call_id":"c1"}}"#
    static let codexMessage = #"{"timestamp":"2026-12-17T10:00:05.000Z","type":"response_item","payload":{"type":"message","role":"assistant","content":[]}}"#
    static let codexComplete = #"{"timestamp":"2026-12-17T10:02:00.000Z","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"x"}}"#
    static let codexAborted = #"{"timestamp":"2026-12-17T10:01:00.000Z","type":"event_msg","payload":{"type":"turn_aborted","reason":"interrupted"}}"#

    private static func codexParsing() {
        var (state, edges) = lines([codexMeta, codexContext, codexStarted, codexUser, codexCall, codexApproval, codexMessage, codexComplete]) {
            AgentTurnParser.codex($0, state: &$1, now: Date(), summaries: true)
        }
        check(edges.map(\.kind) == [.started, .heartbeat, .heartbeat, .waiting, .heartbeat, .completed], "codex: task edges")
        check(state.session == "0199aaaa-bbbb-cccc-dddd-eeeeeeeeeeee" && state.project == "api" && state.model == "gpt-5.5-codex"
              && state.tool == "shell" && state.summary == "Add pagination", "codex: session, project, model, tool, summary")
        (state, edges) = lines([codexStarted, codexAborted]) { AgentTurnParser.codex($0, state: &$1, now: Date(), summaries: true) }
        check(edges.last?.kind == .interrupted, "codex: aborted turn is interrupted")
        (state, edges) = lines([codexComplete]) { AgentTurnParser.codex($0, state: &$1, now: Date(), summaries: true) }
        check(edges.isEmpty, "codex: completion without a task is nothing")
        _ = state
    }

    private static func cursorParsing() {
        let user = #"{"role":"user","message":{"content":[{"type":"text","text":"Rename the module"}]}}"#
        let assistant = #"{"role":"assistant","message":{"content":[{"type":"text","text":"ok"}]}}"#
        var (state, edges) = lines([user, assistant, #"{"type":"turn_ended","status":"success"}"#]) {
            AgentTurnParser.cursor($0, state: &$1, now: Date(), summaries: true)
        }
        check(edges.map(\.kind) == [.started, .heartbeat, .completed] && state.summary == "Rename the module", "cursor: success")
        (state, edges) = lines([user, #"{"type":"turn_ended","status":"error"}"#]) {
            AgentTurnParser.cursor($0, state: &$1, now: Date(), summaries: true)
        }
        check(edges.last?.kind == .failed, "cursor: error")
        (state, edges) = lines([user, #"{"type":"turn_ended","status":"aborted"}"#]) {
            AgentTurnParser.cursor($0, state: &$1, now: Date(), summaries: true)
        }
        check(edges.last?.kind == .interrupted, "cursor: aborted")
        _ = state
    }

    // MARK: Tracker

    private static func tracker() {
        let fileManager = FileManager.default
        // The temporary folder is behind a symlink (/var → /private/var), and
        // listing a folder can return real paths: use the real path throughout.
        let temporary = fileManager.temporaryDirectory
        let realPath = (try? temporary.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath ?? temporary.path
        let root = URL(fileURLWithPath: realPath, isDirectory: true).appendingPathComponent("foxnotch-task-test-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: root) }
        let claudeRoot = root.appendingPathComponent("claude/projects")
        let codexRoot = root.appendingPathComponent("codex/sessions")
        let project = claudeRoot.appendingPathComponent("-Users-me-Code-shop")
        try? fileManager.createDirectory(at: project, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: codexRoot.appendingPathComponent("2026/12/17"), withIntermediateDirectories: true)

        func append(_ url: URL, _ text: String) {
            if !fileManager.fileExists(atPath: url.path) { _ = fileManager.createFile(atPath: url.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        }
        // Timestamps a few seconds old, so replay keeps the open turn.
        func now(_ line: String, _ offset: TimeInterval = 0) -> String {
            let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(offset))
            return line.replacingOccurrences(of: #""timestamp":"2026-12-17T10:0[0-9]:[0-9]{2}.[0-9]{3}Z""#,
                                             with: "\"timestamp\":\"\(stamp)\"", options: .regularExpression)
        }

        let running = project.appendingPathComponent("11111111-2222-3333-4444-555555555555.jsonl")
        let finished = project.appendingPathComponent("aaaaaaaa-2222-3333-4444-555555555555.jsonl")
        append(running, now(claudePrompt, -30) + "\n" + now(claudeToolUse, -20) + "\n")
        append(finished, now(claudePrompt, -60) + "\n" + now(claudeEnd, -50) + "\n")
        // A sub-agent's log one level deeper is not a session.
        let sub = project.appendingPathComponent("11111111-2222-3333-4444-555555555555/subagents")
        try? fileManager.createDirectory(at: sub, withIntermediateDirectories: true)
        append(sub.appendingPathComponent("agent-1.jsonl"), now(claudePrompt) + "\n")

        let tracker = AgentTurnTracker(roots: [AgentTurnTracker.Root(agent: .claude, url: claudeRoot),
                                               AgentTurnTracker.Root(agent: .codex, url: codexRoot)])
        var events = tracker.start()
        check(events.count == 1 && events.first?.kind == .started && events.first?.session == "11111111-2222-3333-4444-555555555555"
              && events.first?.fromLog == true && events.first?.project == "shop", "tracker: launch shows only the running task")
        check(tracker.hasOpenTurns, "tracker: open turn known")

        // A partial line waits for the rest.
        let end = now(claudeEnd)
        append(running, String(end.prefix(40)))
        events = tracker.update(paths: [running.path])
        check(events.isEmpty, "tracker: partial line not read")
        append(running, String(end.dropFirst(40)) + "\n")
        events = tracker.update(paths: [running.path])
        check(events.map(\.kind) == [.completed], "tracker: completion after the rest of the line")
        check(!tracker.hasOpenTurns, "tracker: no open turns")

        // A new session while running: every edge, live.
        let codexLog = codexRoot.appendingPathComponent("2026/12/17/rollout-2026-12-17T10-00-00-0199aaaa-bbbb-cccc-dddd-ffffffffffff.jsonl")
        append(codexLog, [codexContext, codexStarted, codexCall].map { now($0) }.joined(separator: "\n") + "\n")
        events = tracker.update(paths: [codexLog.deletingLastPathComponent().path])
        check(events.first?.kind == .started && events.first?.session == "0199aaaa-bbbb-cccc-dddd-ffffffffffff" && events.first?.agent == .codex,
              "tracker: new Codex log found through its folder, session from the file name")
        check(events.count == 2 && events.last?.activity == "shell", "tracker: heartbeats folded, tool kept")
        append(codexLog, now(codexComplete) + "\n")
        events = tracker.update()
        check(events.map(\.kind) == [.completed], "tracker: Codex completion on a full pass")

        // An old log isn't looked at.
        let old = project.appendingPathComponent("bbbbbbbb-2222-3333-4444-555555555555.jsonl")
        append(old, claudePrompt + "\n")
        try? fileManager.setAttributes([.modificationDate: Date().addingTimeInterval(-3 * 3600)], ofItemAtPath: old.path)
        let fresh = AgentTurnTracker(roots: tracker.roots)
        check(fresh.start().isEmpty, "tracker: logs older than the window are skipped")
    }

    private static func registry() {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("foxnotch-registry-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: folder) }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = fileManager.createFile(atPath: folder.appendingPathComponent("1.json").path,
                               contents: Data(#"{"pid":111,"sessionId":"alive","cwd":"/x","status":"busy"}"#.utf8))
        _ = fileManager.createFile(atPath: folder.appendingPathComponent("2.json").path,
                               contents: Data(#"{"pid":222,"sessionId":"gone"}"#.utf8))
        _ = fileManager.createFile(atPath: folder.appendingPathComponent("3.key").path, contents: Data("x".utf8))
        let ended = ClaudeSessionRegistry.endedSessions(in: [folder]) { $0 == 111 }
        check(ended == ["gone"], "registry: listed session with a dead process has ended")
        check(ClaudeSessionRegistry.isRunning(ProcessInfo.processInfo.processIdentifier), "registry: own process runs")
    }

    private static func openCode() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func reply(_ session: String, completed: Bool, finish: String? = nil, error: String? = nil, at offset: TimeInterval) -> OpenCodeTurnReader.Reply {
            OpenCodeTurnReader.Reply(session: session, updated: base.addingTimeInterval(offset), created: base.addingTimeInterval(offset - 5),
                                     completed: completed ? base.addingTimeInterval(offset) : nil, finish: finish, errorName: error,
                                     model: "claude-opus-5-5", project: "web")
        }
        check(OpenCodeTurnReader.status(of: reply("a", completed: false, at: 0)) == .working, "opencode: writing is working")
        check(OpenCodeTurnReader.status(of: reply("a", completed: true, finish: "tool-calls", at: 0)) == .working, "opencode: tool step is working")
        check(OpenCodeTurnReader.status(of: reply("a", completed: true, finish: "stop", at: 0)) == .finished(.completed, nil), "opencode: stop is completed")
        check(OpenCodeTurnReader.status(of: reply("a", completed: true, error: "MessageAbortedError", at: 0)) == .finished(.interrupted, nil),
              "opencode: abort is interrupted")
        check(OpenCodeTurnReader.status(of: reply("a", completed: true, error: "APIError", at: 0)) == .finished(.failed, "APIError"),
              "opencode: error is a failure")

        let reader = OpenCodeTurnReader(database: URL(fileURLWithPath: "/nonexistent"))
        let now = base.addingTimeInterval(60)
        var events = reader.changes([reply("done", completed: true, finish: "stop", at: 0), reply("run", completed: false, at: 10)], now: now)
        check(events.map(\.kind) == [.started] && events.first?.session == "run", "opencode: first look shows only running sessions")
        events = reader.changes([reply("run", completed: true, finish: "stop", at: 40)], now: now)
        check(events.map(\.kind) == [.completed] && events.first?.agent == .opencode, "opencode: running then stop is completed")
        events = reader.changes([reply("run", completed: true, finish: "stop", at: 40)], now: now)
        check(events.isEmpty, "opencode: completion reported once")
        events = reader.changes([reply("run", completed: false, at: 50)], now: now)
        check(events.map(\.kind) == [.started], "opencode: a new prompt starts a new task")
        check(OpenCodeTurnReader.latestReplies(in: [reply("x", completed: false, at: 0), reply("x", completed: true, finish: "stop", at: 5)]).count == 1,
              "opencode: latest reply per session")
    }
}
#endif
