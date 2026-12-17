import Foundation

/// The command AI agents run as a lifecycle hook: `FoxNotch --agent-hook
/// <claude|codex|gemini>`.
///
/// The agent passes the hook's JSON on stdin. This reads only the event
/// name, the session id, the first line of a submitted prompt (shortened,
/// and only if the user allows it), a notification type, a failure reason,
/// the working folder's name and the name of a tool just used. It never
/// reads transcripts, tool input/output or responses. The event goes to the running app through a private file (owner-only, in
/// Application Support) plus a content-free distributed notification, then
/// the command exits at once with no output (Gemini CLI: `{}`), so it never
/// changes what the agent does.
enum AgentHookBridge {
    static let argument = "--agent-hook"
    static let notificationName = Notification.Name("\(AppIdentity.bundleID).agentHookEvent")

    static var eventsDirectory: URL {
        AppIdentity.supportDirectory.appending(path: "agent-events", directoryHint: .isDirectory)
    }

    /// The app's setting "Show task text" (same preferences domain).
    static let showSummariesKey = "aiTaskSummaries"

    static func run(arguments: [String]) -> Never {
        let agentName = arguments.firstIndex(of: argument).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if let agent = agentName.flatMap(TaskAgent.init(rawValue:)),
           let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
           let event = event(for: agent, json) {
            write(event)
        }
        if agentName == TaskAgent.gemini.rawValue {
            // Gemini CLI parses a hook's stdout as JSON.
            FileHandle.standardOutput.write(Data("{}\n".utf8))
        }
        exit(0)
    }

    /// Maps each agent's documented hook events to a lifecycle event.
    static func event(for agent: TaskAgent, _ json: [String: Any]) -> AgentHookEvent? {
        let name = json["hook_event_name"] as? String ?? ""
        let session = json["session_id"] as? String ?? "default"
        // Hooks fired inside a sub-agent belong to the main task.
        let kind: AgentHookEvent.Kind?
        var detail: String?
        switch (agent, name) {
        case (.claude, "UserPromptSubmit"), (.codex, "UserPromptSubmit"), (.gemini, "BeforeAgent"):
            kind = .started
        case (.claude, "PostToolUse"):
            kind = .heartbeat
        case (.claude, "Stop"), (.codex, "Stop"), (.gemini, "AfterAgent"):
            kind = json["agent_id"] == nil ? .completed : nil
        case (.claude, "StopFailure"):
            kind = .failed
            detail = json["error"] as? String
        case (.claude, "Interrupt"), (.codex, "Interrupt"):
            kind = .interrupted
        case (.claude, "Notification"):
            let type = json["notification_type"] as? String ?? ""
            kind = ["permission_prompt", "elicitation_dialog", "agent_needs_input"].contains(type) ? .waiting : nil
        case (.gemini, "Notification"):
            kind = (json["notification_type"] as? String) == "ToolPermission" ? .waiting : nil
        case (_, "SessionEnd"):
            kind = .ended
        default:
            kind = nil
        }
        guard let kind else { return nil }
        var summary: String?
        if kind == .started, showSummaries, let prompt = json["prompt"] as? String {
            summary = shorten(prompt)
        }
        // The folder's name only, and the tool's name only (never its input).
        let project = AgentLogValue.projectName(json["cwd"] as? String)
        let tool = kind == .heartbeat ? json["tool_name"] as? String : nil
        return AgentHookEvent(agent: agent, session: session, kind: kind, summary: summary, detail: detail, time: Date(),
                              project: project.isEmpty ? nil : project, activity: tool)
    }

    private static var showSummaries: Bool {
        // Same app bundle, so the same preferences as the app.
        UserDefaults.standard.object(forKey: showSummariesKey) as? Bool ?? true
    }

    static func shorten(_ prompt: String) -> String? {
        AgentTaskText.shorten(prompt)
    }

    private static var countsURL: URL {
        AppIdentity.supportDirectory.appending(path: "agent-usage-counts.json")
    }

    private static func write(_ event: AgentHookEvent) {
        let fileManager = FileManager.default
        let directory = eventsDirectory
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if event.kind == .started {
            recordTurn(for: event.agent, at: event.time)
        }
        guard let data = try? JSONEncoder().encode(event) else { return }
        let name = String(format: "%.6f-%@.json", event.time.timeIntervalSince1970, UUID().uuidString)
        let url = directory.appending(path: name)
        guard fileManager.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        DistributedNotificationCenter.default().postNotificationName(notificationName, object: nil, userInfo: nil, deliverImmediately: true)
    }

    private static func recordTurn(for agent: TaskAgent, at time: Date) {
        let todayKey = todayDateString(time)
        var all = (try? Data(contentsOf: countsURL))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String: Any]] } ?? [:]
        var entry = all[agent.rawValue] ?? [:]
        let total = (entry["total"] as? NSNumber)?.intValue ?? 0
        let prevDate = entry["date"] as? String
        let prevToday = (entry["today"] as? NSNumber)?.intValue ?? 0
        entry["total"] = total + 1
        entry["date"] = todayKey
        entry["today"] = (prevDate == todayKey ? prevToday : 0) + 1
        entry["updatedAt"] = time.timeIntervalSince1970
        all[agent.rawValue] = entry
        if let data = try? JSONSerialization.data(withJSONObject: all, options: [.sortedKeys]) {
            try? FileManager.default.createDirectory(at: countsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: countsURL, options: .atomic)
        }
    }

    static func counts(for agent: TaskAgent) -> (today: Int, total: Int, updatedAt: Date?)? {
        guard let data = try? Data(contentsOf: countsURL),
              let all = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]],
              let entry = all[agent.rawValue],
              let total = (entry["total"] as? NSNumber)?.intValue, total > 0 else { return nil }
        let todayKey = todayDateString(Date())
        let storedDate = entry["date"] as? String
        let today = storedDate == todayKey ? ((entry["today"] as? NSNumber)?.intValue ?? 0) : 0
        let updatedAt = (entry["updatedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return (today, total, updatedAt)
    }

    private static func todayDateString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Reads and removes the waiting events, oldest first (app side).
    static func drain() -> [AgentHookEvent] {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(at: eventsDirectory, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) else { return [] }
        let decoder = JSONDecoder()
        var events: [AgentHookEvent] = []
        for file in files {
            if let data = try? Data(contentsOf: file), let event = try? decoder.decode(AgentHookEvent.self, from: data) {
                events.append(event)
            }
            try? fileManager.removeItem(at: file)
        }
        return events
    }
}
