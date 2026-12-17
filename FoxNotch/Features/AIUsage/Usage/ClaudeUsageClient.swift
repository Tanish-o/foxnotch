import Foundation

/// Asks the installed Claude Code for the signed-in account's plan limits,
/// the way an editor integration does: Claude Code's stream-json control
/// protocol (`initialize`, then `get_usage`). Claude Code makes the request
/// with its own sign-in; FOXNOTCH never reads, sees or stores a credential.
///
/// The process sends no prompt, so no model runs and nothing is billed. It
/// starts with no tools, no MCP servers, no hooks, no user or project
/// settings and no session file, in an empty folder of FOXNOTCH's, and
/// stops right after the answer (about a second).
///
/// Verified with Claude Code 2.1.351: the answer is
/// `{"type":"control_response","response":{"subtype":"success",
/// "request_id":"usage","response":{"subscription_type":…,
/// "rate_limits_available":Bool,"rate_limits":{"five_hour":{"utilization":
/// 0–100,"resets_at":…},"seven_day":…,"seven_day_opus":…,
/// "seven_day_sonnet":…}}}}`.
enum ClaudeUsageClient {
    struct Window: Equatable, Sendable {
        var key: String
        var label: String
        var minutes: Int?
        var usedPercent: Double
        var resetsAt: Date?
    }

    struct Report: Equatable, Sendable {
        var plan: String?
        /// Claude Code says this sign-in has plan limits to report.
        var available: Bool
        var windows: [Window]
        var observedAt: Date
    }

    enum Failure: Error, Equatable {
        case couldNotStart
        case timedOut
        /// The installed Claude Code doesn't know `get_usage`.
        case outdated
        case signedOut
        case failed(String)
    }

    /// The windows FOXNOTCH shows, in order. Other keys in the answer are
    /// internal allowances without a public meaning and are left out.
    static let knownWindows: [(key: String, label: String, minutes: Int)] = [
        ("five_hour", "Session", 300),
        ("seven_day", "Weekly", 10_080),
        ("seven_day_opus", "Weekly · Opus", 10_080),
        ("seven_day_sonnet", "Weekly · Sonnet", 10_080),
    ]

    static func arguments() -> [String] {
        [
            "--print", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--no-session-persistence", "--tools", "", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
            "--setting-sources", "", "--settings", #"{"disableAllHooks":true}"#,
        ]
    }

    static let requests: [String] = [
        #"{"type":"control_request","request_id":"initialize","request":{"subtype":"initialize"}}"#,
        #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}"#,
    ]

    // MARK: Parsing

    /// The `usage` control response line, or nil if `line` is something else.
    static func usageResponse(_ line: Data) -> [String: Any]? {
        guard AgentLogValue.contains(line, "\"control_response\""),
              let json = AgentLogValue.object(line), json["type"] as? String == "control_response",
              let response = json["response"] as? [String: Any],
              response["request_id"] as? String == "usage" else { return nil }
        return response
    }

    static func parse(_ response: [String: Any], observed: Date) throws -> Report {
        guard response["subtype"] as? String == "success" else {
            let message = (response["error"] as? String ?? "").lowercased()
            if message.contains("unknown") || message.contains("unsupported") || message.contains("not supported") {
                throw Failure.outdated
            }
            if message.contains("auth") || message.contains("log in") || message.contains("login") || message.contains("sign in") {
                throw Failure.signedOut
            }
            throw Failure.failed("Claude Code didn't report limits")
        }
        let body = response["response"] as? [String: Any] ?? [:]
        let plan = (body["subscription_type"] as? String).flatMap(planName)
        let limits = body["rate_limits"] as? [String: Any] ?? [:]
        var windows: [Window] = []
        for known in knownWindows {
            guard let window = limits[known.key] as? [String: Any],
                  let utilization = AgentLogValue.double(window["utilization"]) else { continue }
            let resets = AgentLogValue.date(window["resets_at"])
            // A window whose reset has passed reports the old period.
            if let resets, resets <= observed { continue }
            windows.append(Window(key: known.key, label: known.label, minutes: known.minutes,
                                  usedPercent: min(100, max(0, utilization)), resetsAt: resets))
        }
        let available = body["rate_limits_available"] as? Bool ?? !windows.isEmpty
        return Report(plan: plan, available: available, windows: windows, observedAt: observed)
    }

    static func planName(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "": nil
        case "pro", "claude_pro": "Pro"
        case "max", "claude_max": "Max"
        case "ultra", "claude_ultra": "Ultra"
        case "team", "claude_team": "Team"
        case "enterprise", "claude_enterprise": "Enterprise"
        case "free": "Free"
        default: raw.capitalized
        }
    }

    // MARK: Running

    /// Blocking; call it off the main thread.
    static func read(executable: URL, environment: [String: String], workingDirectory: URL,
                     timeout: TimeInterval = 25) throws -> Report {
        try? FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments()
        process.environment = environment.merging([
            "DISABLE_AUTOUPDATER": "1",
            "DISABLE_TELEMETRY": "1",
            "DISABLE_ERROR_REPORTING": "1",
        ]) { _, new in new }
        process.currentDirectoryURL = workingDirectory
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw Failure.couldNotStart }

        let timedOut = Flag()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
            if process.isRunning {
                timedOut.set()
                process.terminate()
            }
        }
        for request in requests {
            input.fileHandleForWriting.write(Data((request + "\n").utf8))
        }

        var response: [String: Any]?
        var pending = Data()
        let reader = output.fileHandleForReading
        reading: while response == nil {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            pending.append(chunk)
            // Output is capped: the answer is small.
            if pending.count > 4 << 20 { break }
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                pending.removeSubrange(pending.startIndex...newline)
                if let found = usageResponse(Data(line)) {
                    response = found
                    break reading
                }
            }
        }
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        process.waitUntilExit()

        guard let response else {
            if timedOut.isSet { throw Failure.timedOut }
            // Exited without answering: most likely a version without the
            // control protocol.
            throw Failure.outdated
        }
        return try parse(response, observed: Date())
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }
}
