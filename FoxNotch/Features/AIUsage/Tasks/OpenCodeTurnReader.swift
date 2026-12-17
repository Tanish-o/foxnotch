import Foundation
#if canImport(SQLite3)
import SQLite3
#endif

/// OpenCode's tasks, from its own database (`opencode.db`, OpenCode 1.x),
/// opened read-only. Each session's latest assistant reply says where its
/// task is: still being written, or a step that hands over to the next one
/// (`finish` `tool-calls` / `unknown`), means working; any other finish
/// means completed; an error means failed, or interrupted when it is
/// OpenCode's `MessageAbortedError` (the user stopped it).
///
/// Only the session id, times, finish reason, error name, model and the
/// session's folder are read; never message text or tool output.
final class OpenCodeTurnReader {
    struct Reply: Equatable {
        var session: String
        var updated: Date
        var created: Date
        var completed: Date?
        var finish: String?
        var errorName: String?
        var model: String?
        var project: String?
    }

    enum Status: Equatable {
        case working
        case finished(AgentHookEvent.Kind, String?)
    }

    let database: URL
    private var known: [String: (status: Status, started: Date)] = [:]
    private var started = false

    init(database: URL = OpenCodeUsageReader.databaseURL) {
        self.database = database
    }

    static let query = """
        SELECT m.session_id, m.time_updated,
            json_extract(m.data, '$.time.created'), json_extract(m.data, '$.time.completed'),
            json_extract(m.data, '$.finish'), json_extract(m.data, '$.error.name'),
            json_extract(m.data, '$.modelID'), s.directory
        FROM message m LEFT JOIN session s ON s.id = m.session_id
        WHERE m.time_updated >= ?1
            AND json_valid(m.data)
            AND json_extract(m.data, '$.role') = 'assistant'
        ORDER BY m.time_updated
        """

    static func status(of reply: Reply) -> Status {
        if let error = reply.errorName, !error.isEmpty {
            return error == "MessageAbortedError" ? .finished(.interrupted, nil) : .finished(.failed, error)
        }
        guard reply.completed != nil else { return .working }
        if let finish = reply.finish, ["tool-calls", "unknown"].contains(finish) { return .working }
        return .finished(.completed, nil)
    }

    /// Changes since the last call. The first call reports only sessions
    /// still working (as `started`), never what already finished.
    func update(now: Date = Date()) -> [AgentHookEvent] {
        let replies = Self.latestReplies(in: Self.read(database: database, since: now.addingTimeInterval(-AgentTurnTracker.recentWindow)))
        defer { started = true }
        return changes(replies, now: now)
    }

    func changes(_ replies: [Reply], now: Date) -> [AgentHookEvent] {
        var events: [AgentHookEvent] = []
        for reply in replies {
            let status = Self.status(of: reply)
            let previous = known[reply.session]
            func event(_ kind: AgentHookEvent.Kind, _ time: Date, _ detail: String? = nil) -> AgentHookEvent {
                AgentHookEvent(agent: .opencode, session: reply.session, kind: kind, summary: nil, detail: detail, time: time,
                               project: reply.project, model: reply.model, fromLog: true)
            }
            switch (previous?.status, status) {
            case (nil, .working), (.finished?, .working):
                guard started || now.timeIntervalSince(reply.updated) < TaskAgent.opencode.quietLimit else { break }
                known[reply.session] = (status, reply.created)
                events.append(event(.started, reply.created))
            case (.working?, .working):
                events.append(event(.heartbeat, reply.updated))
            case (.working?, .finished(let kind, let detail)):
                events.append(event(kind, reply.completed ?? reply.updated, detail))
                known[reply.session] = (status, previous?.started ?? reply.created)
            case (nil, .finished), (.finished?, .finished):
                known[reply.session] = (status, previous?.started ?? reply.created)
            }
        }
        return events
    }

    /// The newest reply per session (input ordered by update time).
    static func latestReplies(in replies: [Reply]) -> [Reply] {
        var latest: [String: Reply] = [:]
        for reply in replies { latest[reply.session] = reply }
        return latest.values.sorted { $0.updated < $1.updated }
    }

    var hasWorkingSessions: Bool {
        known.values.contains { $0.status == .working }
    }

    static func read(database: URL, since: Date) -> [Reply] {
        #if canImport(SQLite3)
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 300)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970 * 1000))

        func text(_ column: Int32) -> String? {
            guard let raw = sqlite3_column_text(statement, column) else { return nil }
            let value = String(cString: raw)
            return value.isEmpty ? nil : value
        }
        func time(_ column: Int32) -> Date? {
            guard sqlite3_column_type(statement, column) != SQLITE_NULL else { return nil }
            let raw = Double(sqlite3_column_int64(statement, column))
            guard raw > 0 else { return nil }
            return Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw)
        }

        var replies: [Reply] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let session = text(0), let updated = time(1) else { continue }
            let project = AgentLogValue.projectName(text(7))
            replies.append(Reply(session: session, updated: updated, created: time(2) ?? updated, completed: time(3),
                                 finish: text(4), errorName: text(5), model: text(6),
                                 project: project.isEmpty ? nil : project))
        }
        return replies
        #else
        return []
        #endif
    }
}
