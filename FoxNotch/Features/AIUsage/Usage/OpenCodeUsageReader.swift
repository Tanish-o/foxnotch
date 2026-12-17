import Foundation
#if canImport(SQLite3)
import SQLite3
#endif

/// Reads OpenCode's own token counts from its database
/// (`~/.local/share/opencode/opencode.db`, OpenCode 1.x: table `message`,
/// one JSON document per message in `data`; `session.directory`).
///
/// Opened read-only. The query extracts only the role, model, token
/// counters, OpenCode's own cost figure, the completion time and the
/// session's folder; message text and tool output never leave the
/// database. Only finished replies are read, so a reply still being
/// written is counted once, complete, on a later refresh.
enum OpenCodeUsageReader {
    static var databaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/opencode/opencode.db")
    }

    static var isInstalledDatabasePresent: Bool {
        FileManager.default.fileExists(atPath: databaseURL.path)
    }

    static let query = """
        SELECT m.id, m.session_id,
            json_extract(m.data, '$.modelID'), json_extract(m.data, '$.providerID'),
            json_extract(m.data, '$.tokens.input'), json_extract(m.data, '$.tokens.output'),
            json_extract(m.data, '$.tokens.reasoning'), json_extract(m.data, '$.tokens.cache.read'),
            json_extract(m.data, '$.tokens.cache.write'), json_extract(m.data, '$.cost'),
            json_extract(m.data, '$.time.completed'), s.directory
        FROM message m LEFT JOIN session s ON s.id = m.session_id
        WHERE m.time_updated >= ?1
            AND json_valid(m.data)
            AND json_extract(m.data, '$.role') = 'assistant'
            AND json_extract(m.data, '$.time.completed') IS NOT NULL
        """

    /// Finished replies updated since `since`. Empty when there is no
    /// database or it can't be read (an older layout, or locked).
    static func records(since: Date, database: URL = databaseURL) -> [AgentUsageRecord] {
        #if canImport(SQLite3)
        guard FileManager.default.fileExists(atPath: database.path) else { return [] }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            return []
        }
        sqlite3_busy_timeout(db, 500)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(statement, 1, Int64(since.timeIntervalSince1970 * 1000))

        func text(_ column: Int32) -> String {
            guard let raw = sqlite3_column_text(statement, column) else { return "" }
            return String(cString: raw)
        }
        func count(_ column: Int32) -> Int {
            max(0, Int(min(sqlite3_column_int64(statement, column), 1_000_000_000_000)))
        }

        var records: [AgentUsageRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let reasoning = count(6)
            let tokens = AgentTokens(input: count(4), output: count(5) + reasoning,
                                     cacheRead: count(7), cacheWrite: count(8), reasoning: reasoning)
            guard !tokens.isEmpty else { continue }
            let model = text(2)
            let provider = text(3)
            let cost = sqlite3_column_double(statement, 9)
            let completed = Double(sqlite3_column_int64(statement, 10))
            records.append(AgentUsageRecord(
                source: .opencode,
                key: "opencode:\(text(0))",
                date: Date(timeIntervalSince1970: completed > 100_000_000_000 ? completed / 1000 : completed),
                model: provider.isEmpty ? model : "\(provider)/\(model)",
                project: AgentLogValue.projectName(text(11)),
                session: text(1),
                tokens: tokens,
                // OpenCode's own figure; 0 means it has no price (a
                // subscription or free model), not that it was free.
                reportedCostUSD: cost > 0 && cost.isFinite ? cost : nil
            ))
        }
        return records
        #else
        return []
        #endif
    }
}
