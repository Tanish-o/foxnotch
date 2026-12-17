import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Following agent tasks from the agents' own session logs, without hooks.
//
// Each agent appends one JSON object per line to a session file while it
// works. A user's prompt opens a turn, the agent's steps keep it going and
// an explicit marker closes it: the reply's stop reason, a task-complete
// event, an interruption or an error. Only those markers count: a quiet or
// closed file is never read as "completed".
//
// Privacy: lines are decoded only for their timestamps, stop reasons,
// event types, model, working folder (its name only), tool names and error
// codes. The first line of a prompt is kept only when the user allows task
// text (the same setting the hooks use). Nothing read here is stored on disk.
//
// Formats, checked 2026-12-17 against the real tools (TECHNICAL_NOTES ›
// Agent task monitoring):
// - Claude Code 2.1.351: `~/.claude/projects/<folder>/<session>.jsonl`.
// - Codex 0.178.0: `~/.codex/sessions/YYYY/MM/DD/rollout-…-<session>.jsonl`
//   (`event_msg` `task_started` / `task_complete` / `turn_aborted`).
// - Cursor: `~/.cursor/projects/<slug>/agent-transcripts/…` (role lines and
//   a `turn_ended` line; not verified with a real Cursor install).

/// Where a session log's current turn is.
struct AgentTurnState: Equatable, Sendable {
    var open = false
    var startedAt: Date?
    var lastActivity: Date?
    var project: String?
    var model: String?
    /// The last tool the agent used (its name only).
    var tool: String?
    var summary: String?
    /// Codex: the session id from `session_meta`.
    var session: String?
}

/// One change a log line shows.
struct AgentTurnEdge: Equatable, Sendable {
    var kind: AgentHookEvent.Kind
    var time: Date
    var detail: String?
}

enum AgentTurnParser {
    // MARK: Claude Code

    static func claude(_ line: Data, state: inout AgentTurnState, now: Date, summaries: Bool) -> [AgentTurnEdge] {
        if contains(line, #""type":"assistant""#) {
            return claudeAssistant(line, state: &state, now: now)
        }
        if contains(line, #""type":"user""#) {
            // Tool results arrive inside a turn and can be large: no need to
            // decode them to know that work goes on.
            if state.open, contains(line, #""tool_result""#), !contains(line, "[Request interrupted by user") {
                return activity(&state, at: nil, now: now)
            }
            guard let json = object(line), json["type"] as? String == "user",
                  json["isSidechain"] as? Bool != true else { return [] }
            let time = date(json["timestamp"]) ?? now
            adopt(json, into: &state)
            if json["isMeta"] as? Bool == true || json["isCompactSummary"] as? Bool == true {
                return state.open ? activity(&state, at: time, now: now) : []
            }
            let texts = messageTexts(json)
            if texts.contains(where: { $0.hasPrefix("[Request interrupted by user") }) {
                return close(&state, .interrupted, at: time, detail: nil)
            }
            // Local commands (/clear, /model …) and their output ask the model
            // nothing; a command that does starts work with the reply.
            if texts.contains(where: { $0.hasPrefix("<command-name>") || $0.hasPrefix("<local-command-") || $0.hasPrefix("<command-message>") }) {
                return []
            }
            if texts.isEmpty && !state.open { return [] }
            if state.open { return activity(&state, at: time, now: now) }
            state.summary = summaries ? texts.lazy.compactMap(AgentTaskText.shorten).first : nil
            return open(&state, at: time)
        }
        if state.open, contains(line, #""type":"system""#) {
            return activity(&state, at: nil, now: now)
        }
        return []
    }

    private static func claudeAssistant(_ line: Data, state: inout AgentTurnState, now: Date) -> [AgentTurnEdge] {
        guard let json = object(line), json["type"] as? String == "assistant",
              let message = json["message"] as? [String: Any] else { return [] }
        // A sub-agent's own ending is not the end of the task it serves.
        if json["isSidechain"] as? Bool == true {
            return state.open ? activity(&state, at: date(json["timestamp"]), now: now) : []
        }
        adopt(json, into: &state)
        let time = date(json["timestamp"]) ?? now
        let model = message["model"] as? String ?? ""
        if json["isApiErrorMessage"] as? Bool == true {
            // An error written in place of a reply (a spent limit, an
            // overloaded API) stops the task without finishing it.
            let reason = (json["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "error"
            guard state.open else { return [] }
            return close(&state, .failed, at: time, detail: reason)
        }
        // Output a client writes with the assistant role, not a model reply.
        if model.hasPrefix("<") { return [] }
        if !model.isEmpty { state.model = model }
        switch message["stop_reason"] as? String {
        case "end_turn", "stop_sequence", "max_tokens", "refusal":
            return close(&state, .completed, at: time, detail: nil)
        default:
            for block in message["content"] as? [[String: Any]] ?? [] where block["type"] as? String == "tool_use" {
                if let name = block["name"] as? String, !name.isEmpty { state.tool = name }
            }
            // A reply with no prompt seen (a resumed session, or a command
            // that asks the model) opens the turn.
            return state.open ? activity(&state, at: time, now: now) : open(&state, at: time)
        }
    }

    /// The person's own text in a user line (never a tool result's).
    private static func messageTexts(_ json: [String: Any]) -> [String] {
        let content = (json["message"] as? [String: Any])?["content"]
        if let text = content as? String { return [text] }
        return (content as? [[String: Any]] ?? []).compactMap { block in
            block["type"] as? String == "text" ? block["text"] as? String : nil
        }
    }

    private static func adopt(_ json: [String: Any], into state: inout AgentTurnState) {
        if let name = project(json["cwd"]) { state.project = name }
    }

    // MARK: Codex

    static func codex(_ line: Data, state: inout AgentTurnState, now: Date, summaries: Bool) -> [AgentTurnEdge] {
        // Most lines are large response items; a turn's edges are short
        // `event_msg` lines, `turn_context` and `session_meta`.
        let isEvent = contains(line, #""type":"event_msg""#)
        if !isEvent, state.open, contains(line, #""type":"response_item""#) {
            guard contains(line, #""function_call""#) || contains(line, #""custom_tool_call""#) || contains(line, #""local_shell_call""#),
                  let json = object(line), let payload = json["payload"] as? [String: Any] else {
                return activity(&state, at: nil, now: now)
            }
            if let name = payload["name"] as? String, !name.isEmpty {
                state.tool = name
            } else if payload["type"] as? String == "local_shell_call" {
                state.tool = "shell"
            }
            return activity(&state, at: date(json["timestamp"]), now: now)
        }
        guard isEvent || contains(line, #""type":"turn_context""#) || contains(line, #""type":"session_meta""#),
              let json = object(line), let payload = json["payload"] as? [String: Any] else { return [] }
        let time = date(json["timestamp"]) ?? now
        switch json["type"] as? String {
        case "session_meta":
            if let id = payload["id"] as? String, !id.isEmpty { state.session = id }
            if let name = project(payload["cwd"]) { state.project = name }
            return []
        case "turn_context":
            if let name = project(payload["cwd"]) { state.project = name }
            if let model = payload["model"] as? String, !model.isEmpty { state.model = model }
            return []
        default:
            break
        }
        switch payload["type"] as? String {
        case "task_started":
            let started = AgentLogValue.unixDate(payload["started_at"]) ?? time
            if state.open { return activity(&state, at: started, now: now) }
            return open(&state, at: started)
        case "user_message":
            if summaries, let text = payload["message"] as? String, let line = AgentTaskText.shorten(text) {
                state.summary = line
            }
            return state.open ? activity(&state, at: time, now: now) : []
        case "task_complete":
            return close(&state, .completed, at: AgentLogValue.unixDate(payload["completed_at"]) ?? time, detail: nil)
        case "turn_aborted":
            return close(&state, .interrupted, at: time, detail: nil)
        case "error":
            // A turn-ending error (retried stream errors are `stream_error`).
            return close(&state, .failed, at: time, detail: "error")
        case "exec_approval_request", "apply_patch_approval_request", "request_user_input":
            guard state.open else { return [] }
            state.lastActivity = time
            return [AgentTurnEdge(kind: .waiting, time: time)]
        default:
            return state.open ? activity(&state, at: time, now: now) : []
        }
    }

    // MARK: Cursor

    static func cursor(_ line: Data, state: inout AgentTurnState, now: Date, summaries: Bool) -> [AgentTurnEdge] {
        guard let json = object(line) else { return [] }
        if json["type"] as? String == "turn_ended" {
            switch (json["status"] as? String ?? "").lowercased() {
            case "success": return close(&state, .completed, at: now, detail: nil)
            case "aborted", "cancelled", "canceled", "interrupted": return close(&state, .interrupted, at: now, detail: nil)
            default: return close(&state, .failed, at: now, detail: nil)
            }
        }
        switch json["role"] as? String {
        case "user":
            // A prompt sent while a turn was open starts a new one; how the
            // old one ended isn't known, so it is closed without a result.
            state.open = false
            if summaries {
                let message = json["message"] as? [String: Any]
                let content = message?["content"] ?? json["content"]
                let text = (content as? String) ?? (content as? [[String: Any]])?.lazy.compactMap { $0["text"] as? String }.first
                state.summary = text.flatMap(AgentTaskText.shorten)
            } else {
                state.summary = nil
            }
            return open(&state, at: now)
        case "assistant":
            return state.open ? activity(&state, at: now, now: now) : open(&state, at: now)
        default:
            return []
        }
    }

    // MARK: Edges

    private static func open(_ state: inout AgentTurnState, at time: Date) -> [AgentTurnEdge] {
        state.open = true
        state.startedAt = time
        state.lastActivity = time
        state.tool = nil
        return [AgentTurnEdge(kind: .started, time: time)]
    }

    private static func activity(_ state: inout AgentTurnState, at time: Date?, now: Date) -> [AgentTurnEdge] {
        guard state.open else { return [] }
        let moment = time ?? now
        state.lastActivity = max(state.lastActivity ?? moment, moment)
        return [AgentTurnEdge(kind: .heartbeat, time: moment)]
    }

    private static func close(_ state: inout AgentTurnState, _ kind: AgentHookEvent.Kind, at time: Date, detail: String?) -> [AgentTurnEdge] {
        guard state.open else { return [] }
        state.open = false
        state.lastActivity = time
        return [AgentTurnEdge(kind: kind, time: time, detail: detail)]
    }

    // MARK: Helpers

    static func contains(_ line: Data, _ needle: String) -> Bool {
        AgentLogValue.contains(line, needle)
    }

    static func object(_ line: Data) -> [String: Any]? {
        AgentLogValue.object(line)
    }

    static func date(_ value: Any?) -> Date? {
        AgentLogValue.date(value)
    }

    /// A working folder's name (never its path).
    static func project(_ value: Any?) -> String? {
        let name = AgentLogValue.projectName(value as? String)
        return name.isEmpty ? nil : name
    }
}

// MARK: - Tracker

/// Reads the session logs that grew since the last look and turns their
/// edges into task events. Not thread-safe: one owner, one queue.
final class AgentTurnTracker {
    struct Root: Equatable, Sendable {
        var agent: TaskAgent
        var url: URL
    }

    private struct FileState {
        var agent: TaskAgent
        var offset: UInt64
        var identity: UInt64
        var modified: Date
        var state = AgentTurnState()
    }

    let roots: [Root]
    /// Allow the first line of a prompt as the task text.
    var summaries = true
    private var files: [String: FileState] = [:]

    /// Logs not written to for this long aren't looked at when found.
    static let recentWindow: TimeInterval = 30 * 60
    /// A file first seen at launch is read from at most this far back.
    static let replayBytes: UInt64 = 2 * 1024 * 1024
    /// At most this much new text is read from one file per pass.
    static let maxBytesPerPass = 8 * 1024 * 1024

    init(roots: [Root]) {
        self.roots = roots
    }

    static var standardRoots: [Root] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            Root(agent: .claude, url: home.appendingPathComponent(".claude/projects", isDirectory: true)),
            Root(agent: .claude, url: home.appendingPathComponent(".config/claude/projects", isDirectory: true)),
            Root(agent: .codex, url: home.appendingPathComponent(".codex/sessions", isDirectory: true)),
            Root(agent: .cursor, url: home.appendingPathComponent(".cursor/projects", isDirectory: true)),
        ]
    }

    /// True while a turn is open in some log and not silent past its
    /// agent's quiet limit (the owner polls only then).
    var hasOpenTurns: Bool {
        let now = Date()
        return files.values.contains { file in
            file.state.open && now.timeIntervalSince(file.state.lastActivity ?? file.modified) < file.agent.quietLimit
        }
    }

    /// The root folders that exist, for the file-system watcher.
    var existingRoots: [Root] {
        roots.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    /// First look: every recent log, read to its end without reporting
    /// what already happened. Turns still open come back as `started`
    /// events (dated when they began), so a task already running shows.
    func start(now: Date = Date()) -> [AgentHookEvent] {
        var events: [AgentHookEvent] = []
        for (path, agent) in discover(now: now) {
            events += read(path, agent: agent, replay: true, now: now)
        }
        return events
    }

    /// Reads the given changed paths, or with nil every known log written
    /// recently or holding an open turn (and, with `discoverNew`, any new
    /// log in the folders: only after macOS dropped file events).
    func update(paths: [String]? = nil, discoverNew: Bool = true, now: Date = Date()) -> [AgentHookEvent] {
        var targets: [(String, TaskAgent)] = []
        if let paths {
            for path in paths {
                if let known = files[path] {
                    targets.append((path, known.agent))
                } else if let agent = agent(forLog: path) {
                    targets.append((path, agent))
                } else if !path.hasSuffix(".jsonl"), let root = roots.first(where: { path == $0.url.path || path.hasPrefix($0.url.path + "/") }) {
                    // A new folder (Codex starts one per day): look for new
                    // logs below it only.
                    var isDirectory: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                    let folder = Root(agent: root.agent, url: URL(fileURLWithPath: path, isDirectory: true))
                    for (found, agent) in discover(now: now, roots: [folder]) where files[found] == nil {
                        targets.append((found, agent))
                    }
                }
            }
        } else {
            for (path, file) in files where file.state.open || now.timeIntervalSince(file.modified) < Self.recentWindow {
                targets.append((path, file.agent))
            }
            if discoverNew {
                for (found, agent) in discover(now: now) where files[found] == nil {
                    targets.append((found, agent))
                }
            }
        }
        var seen = Set<String>()
        var events: [AgentHookEvent] = []
        for (path, agent) in targets where seen.insert(path).inserted {
            events += read(path, agent: agent, replay: false, now: now)
        }
        forgetOld(now: now)
        return events
    }

    /// Open turns per session, for the Claude process check.
    var openSessions: [(agent: TaskAgent, session: String)] {
        files.compactMap { path, file in
            file.state.open ? (file.agent, session(for: path, agent: file.agent, state: file.state)) : nil
        }
    }

    // MARK: Files

    /// The log type a path belongs to, if it is a session log FOXNOTCH reads.
    func agent(forLog path: String) -> TaskAgent? {
        guard path.hasSuffix(".jsonl"), let root = roots.first(where: { path.hasPrefix($0.url.path + "/") }) else { return nil }
        let relative = path.dropFirst(root.url.path.count + 1).split(separator: "/")
        switch root.agent {
        case .claude:
            // <folder>/<session>.jsonl; sub-agents live one level deeper.
            return relative.count == 2 ? .claude : nil
        case .codex:
            return relative.last?.hasPrefix("rollout-") == true ? .codex : nil
        case .cursor:
            return relative.count >= 3 && relative[1] == "agent-transcripts" ? .cursor : nil
        default:
            return nil
        }
    }

    private func discover(now: Date, roots selected: [Root]? = nil) -> [(String, TaskAgent)] {
        let fileManager = FileManager.default
        var result: [(String, TaskAgent)] = []
        for root in selected ?? roots where fileManager.fileExists(atPath: root.url.path) {
            guard let enumerator = fileManager.enumerator(
                at: root.url,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                // Stay shallow: no agent keeps session logs deeper than this.
                if enumerator.level > 4 { enumerator.skipDescendants(); continue }
                guard url.pathExtension == "jsonl",
                      let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate,
                      now.timeIntervalSince(modified) < Self.recentWindow,
                      let agent = agent(forLog: url.path) else { continue }
                result.append((url.path, agent))
            }
        }
        return result
    }

    private func read(_ path: String, agent: TaskAgent, replay: Bool, now: Date) -> [AgentHookEvent] {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value else {
            // Gone: forget it. Its turn isn't called finished: that isn't known.
            files[path] = nil
            return []
        }
        let identity = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let modified = attributes[.modificationDate] as? Date ?? now
        var file = files[path] ?? FileState(agent: agent, offset: 0, identity: identity, modified: modified)
        var replaying = replay && files[path] == nil
        if file.identity != identity || size < file.offset {
            // Replaced or rewritten: read it again, without replaying edges.
            file = FileState(agent: agent, offset: 0, identity: identity, modified: modified, state: file.state)
            replaying = true
        }
        if replaying, size > Self.replayBytes {
            file.offset = size - Self.replayBytes
        }
        guard size > file.offset, let handle = FileHandle(forReadingAtPath: path) else {
            file.modified = modified
            files[path] = file
            return []
        }
        defer { try? handle.close() }
        let skipFirstLine = replaying && file.offset > 0
        try? handle.seek(toOffset: file.offset)
        let length = Int(min(size - file.offset, UInt64(Self.maxBytesPerPass)))
        let data = (try? handle.read(upToCount: length)) ?? Data()

        var edges: [AgentTurnEdge] = []
        var consumed = 0
        var start = data.startIndex
        var first = true
        while let newline = data[start...].firstIndex(of: 0x0A) {
            let line = data[start..<newline]
            consumed = newline - data.startIndex + 1
            start = data.index(after: newline)
            if first && skipFirstLine { first = false; continue }
            first = false
            guard !line.isEmpty else { continue }
            let lineEdges = parse(Data(line), agent: agent, state: &file.state, now: now)
            if !replaying { edges += lineEdges }
        }
        file.offset += UInt64(consumed)
        file.modified = modified
        files[path] = file

        let session = session(for: path, agent: agent, state: file.state)
        if replaying {
            // Only a turn still going (and not silent for long) matters.
            guard file.state.open, let last = file.state.lastActivity,
                  now.timeIntervalSince(last) < agent.quietLimit else { return [] }
            return [event(agent: agent, session: session, kind: .started,
                          time: file.state.startedAt ?? last, detail: nil, state: file.state)]
        }
        // Several edges from one read: keep the turn's start, its end and
        // the latest activity; drop the heartbeats in between.
        var result: [AgentHookEvent] = []
        for (index, edge) in edges.enumerated() {
            if edge.kind == .heartbeat, index < edges.count - 1, edges[index + 1].kind == .heartbeat { continue }
            result.append(event(agent: agent, session: session, kind: edge.kind, time: edge.time, detail: edge.detail, state: file.state))
        }
        return result
    }

    private func parse(_ line: Data, agent: TaskAgent, state: inout AgentTurnState, now: Date) -> [AgentTurnEdge] {
        switch agent {
        case .claude: AgentTurnParser.claude(line, state: &state, now: now, summaries: summaries)
        case .codex: AgentTurnParser.codex(line, state: &state, now: now, summaries: summaries)
        case .cursor: AgentTurnParser.cursor(line, state: &state, now: now, summaries: summaries)
        case .gemini, .opencode: []
        }
    }

    private func event(agent: TaskAgent, session: String, kind: AgentHookEvent.Kind, time: Date,
                       detail: String?, state: AgentTurnState) -> AgentHookEvent {
        AgentHookEvent(agent: agent, session: session, kind: kind,
                       summary: kind == .started ? state.summary : nil, detail: detail, time: time,
                       project: state.project, model: state.model, activity: state.tool, fromLog: true)
    }

    /// The session id an agent's hooks use for this log: Claude Code and
    /// Cursor name the file after it; Codex puts it at the end of the name.
    func session(for path: String, agent: TaskAgent, state: AgentTurnState) -> String {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        switch agent {
        case .codex:
            if let session = state.session { return session }
            return stem.count > 36 ? String(stem.suffix(36)) : stem
        default:
            return stem
        }
    }

    private func forgetOld(now: Date) {
        files = files.filter { _, file in file.state.open || now.timeIntervalSince(file.modified) < Self.recentWindow * 2 }
    }
}

// MARK: - Claude Code's process registry

/// Claude Code lists each running session in `~/.claude/sessions/<pid>.json`
/// (`pid`, `sessionId`; other fields are ignored). A session listed there
/// whose process is gone has ended: if its turn was still open, it stopped
/// without finishing. A session that isn't listed tells nothing.
enum ClaudeSessionRegistry {
    static var folders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home.appendingPathComponent(".claude/sessions", isDirectory: true),
                home.appendingPathComponent(".config/claude/sessions", isDirectory: true)]
    }

    struct Entry: Equatable {
        var pid: Int32
        var session: String
    }

    static func entries(in folders: [URL] = folders) -> [Entry] {
        var result: [Entry] = []
        for folder in folders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names where name.hasSuffix(".json") {
                guard let data = FileManager.default.contents(atPath: folder.appendingPathComponent(name).path),
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let pid = (json["pid"] as? NSNumber)?.int32Value, pid > 0,
                      let session = json["sessionId"] as? String, !session.isEmpty else { continue }
                result.append(Entry(pid: pid, session: session))
            }
        }
        return result
    }

    /// Sessions listed with a process that no longer runs.
    static func endedSessions(in folders: [URL] = folders, isRunning: (Int32) -> Bool = isRunning) -> Set<String> {
        let all = entries(in: folders)
        let running = Set(all.filter { isRunning($0.pid) }.map(\.session))
        return Set(all.map(\.session)).subtracting(running)
    }

    static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
