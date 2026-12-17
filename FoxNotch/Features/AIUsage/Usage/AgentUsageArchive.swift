import Foundation

/// Token usage per day, model and project, built from the agents' own
/// local logs and kept on this Mac (`<Application Support>/agent-usage/`,
/// owner-only). It holds numbers, model names, day keys and project folder
/// names, nothing else.
///
/// Reading is incremental: each log keeps its read position and parser
/// context, so a refresh reads only what was appended since. A response is
/// counted once (its key is remembered for the retention period), however
/// many lines or copied files repeat it. A log that shrank or was replaced
/// is read again from the start; already-counted responses are skipped.
///
/// History only covers what the logs still hold when first read (Claude
/// Code, for example, deletes transcripts after 30 days by default); the
/// summary says from when it counts.
final class AgentUsageArchive: @unchecked Sendable {
    static let retentionDays = 60
    /// A single pass reads at most this much of one log; the rest follows
    /// on the next refresh.
    static let maxBytesPerFilePerPass: UInt64 = 256 << 20

    struct Bucket: Codable, Equatable, Sendable {
        var day: String
        var source: AgentUsageSource
        var model: String
        var project: String
        var tokens = AgentTokens()
        var requests = 0
        /// API-equivalent estimate of the priced part (see `AgentPricing`).
        var costUSD = 0.0
        /// Tokens of responses whose model has no verified price.
        var unpricedTokens = 0
    }

    struct FileCursor: Codable, Equatable, Sendable {
        var offset: UInt64 = 0
        var size: UInt64 = 0
        var modified: Date = .distantPast
        var identity: UInt64 = 0
        var state = AgentLogParserState()
    }

    struct Stored: Codable, Sendable {
        var version = 1
        var buckets: [String: Bucket] = [:]
        /// Response keys already counted, with their day.
        var seen: [String: String] = [:]
        var cursors: [String: FileCursor] = [:]
        /// The newest limit reading found in each agent's logs.
        var limits: [String: AgentLogLimits] = [:]
        var lastActivity: [String: Date] = [:]
        /// When this archive first read the logs.
        var started: Date?
        var lastScan: Date?
    }

    /// Where the logs are. Overridable for tests.
    struct Locations: Sendable {
        var claudeProjects: [URL]
        var codexSessions: [URL]
        var geminiTemp: [URL]

        static var standard: Locations {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return Locations(
                claudeProjects: [home.appendingPathComponent(".claude/projects"),
                                 home.appendingPathComponent(".config/claude/projects")],
                codexSessions: [home.appendingPathComponent(".codex/sessions"),
                                home.appendingPathComponent(".codex/archived_sessions")],
                geminiTemp: [home.appendingPathComponent(".gemini/tmp")]
            )
        }
    }

    private let fileURL: URL
    private let locations: Locations
    private let lock = NSLock()
    private var stored = Stored()
    private var loaded = false

    init(directory: URL, locations: Locations = .standard) {
        fileURL = directory.appendingPathComponent("archive.json")
        self.locations = locations
    }

    // MARK: Scanning

    struct ScanResult: Sendable {
        var newRecords = 0
        var filesRead = 0
        var errors: [String] = []
    }

    /// Reads what the given agents appended to their logs since the last
    /// scan. Blocking: call it off the main thread. `extra` records come
    /// from readers that aren't line logs (OpenCode's database).
    @discardableResult
    func scan(_ sources: Set<AgentUsageSource>, extra: [AgentUsageRecord] = [], now: Date = Date()) -> ScanResult {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        if stored.started == nil { stored.started = now }
        var result = ScanResult()
        let horizon = Self.dayKey(now.addingTimeInterval(-Double(Self.retentionDays) * 86_400))
        let oldest = now.addingTimeInterval(-Double(Self.retentionDays) * 86_400)
        var present = Set<String>()

        for source in sources.sorted(by: { $0.rawValue < $1.rawValue }) where source != .opencode {
            for file in logFiles(source, modifiedAfter: oldest) {
                present.insert(file.path)
                if readFile(file, source: source, horizon: horizon, now: now, result: &result) {
                    result.filesRead += 1
                }
            }
        }
        for record in extra { ingest(record, horizon: horizon, result: &result) }

        // Forget logs that are gone or outside the retention period, and
        // counted keys and buckets older than it.
        stored.cursors = stored.cursors.filter { path, _ in
            present.contains(path) || !sources.contains(where: { path.contains(Self.marker($0)) })
        }
        stored.seen = stored.seen.filter { $0.value >= horizon }
        stored.buckets = stored.buckets.filter { $0.value.day >= horizon }
        stored.lastScan = now
        save()
        return result
    }

    private static func marker(_ source: AgentUsageSource) -> String {
        switch source {
        case .claude: "/projects/"
        case .codex: "/.codex/"
        case .gemini: "/.gemini/tmp/"
        case .opencode: "/opencode/"
        }
    }

    /// The agent's log files changed within the retention period.
    func logFiles(_ source: AgentUsageSource, modifiedAfter oldest: Date) -> [URL] {
        let roots: [URL]
        let accepts: (URL) -> Bool
        switch source {
        case .claude:
            roots = locations.claudeProjects
            accepts = { $0.pathExtension == "jsonl" }
        case .codex:
            roots = locations.codexSessions
            accepts = { $0.pathExtension == "jsonl" && $0.lastPathComponent.hasPrefix("rollout-") }
        case .gemini:
            roots = locations.geminiTemp
            accepts = { url in
                url.deletingLastPathComponent().lastPathComponent == "chats"
                    && url.lastPathComponent.hasPrefix("session-")
                    && (url.pathExtension == "jsonl" || url.pathExtension == "json")
            }
        case .opencode:
            return []
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        var files: [URL] = []
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator where accepts(url) {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                      (values.contentModificationDate ?? .distantPast) >= oldest else { continue }
                files.append(url)
            }
        }
        return files
    }

    /// Reads one log from its last position. True when anything was read.
    private func readFile(_ url: URL, source: AgentUsageSource, horizon: String, now: Date, result: inout ScanResult) -> Bool {
        let path = url.path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return false }
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let modified = attributes[.modificationDate] as? Date ?? .distantPast
        let identity = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        var cursor = stored.cursors[path] ?? FileCursor()
        if cursor.identity != identity || size < cursor.offset {
            // New, replaced or rewritten: from the start. Counted responses
            // are recognised by their keys.
            cursor = FileCursor(identity: identity)
        }
        guard size != cursor.offset || modified != cursor.modified else { return false }

        if source == .gemini, url.pathExtension == "json" {
            // A whole document, rewritten in place: read it all again.
            if let data = try? Data(contentsOf: url) {
                for record in AgentLogParser.geminiDocument(data, now: now) {
                    ingest(record, horizon: horizon, result: &result)
                }
            }
            cursor.offset = size
        } else {
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                result.errors.append("Couldn't open a \(source.displayName) log")
                return false
            }
            defer { try? handle.close() }
            do {
                try handle.seek(toOffset: cursor.offset)
            } catch {
                return false
            }
            var pending = Data()
            var consumed = cursor.offset
            let limit = cursor.offset + Self.maxBytesPerFilePerPass
            var state = cursor.state
            reading: while consumed < limit {
                let chunk = autoreleasingRead(handle)
                if chunk.isEmpty { break }
                pending.append(chunk)
                var start = pending.startIndex
                while let newline = pending[start...].firstIndex(of: 0x0A) {
                    let line = pending[start..<newline]
                    if !line.isEmpty {
                        for event in AgentLogParser.parse(source, line: Data(line), state: &state, now: now) {
                            apply(event, source: source, horizon: horizon, result: &result)
                        }
                    }
                    consumed += UInt64(newline - start + 1)
                    start = pending.index(after: newline)
                    if consumed >= limit { break reading }
                }
                pending = Data(pending[start...])
            }
            // A last line without its newline is still being written: it is
            // read again, whole, next time.
            cursor.offset = consumed
            cursor.state = state
        }
        cursor.size = size
        cursor.modified = modified
        stored.cursors[path] = cursor
        return true
    }

    private func autoreleasingRead(_ handle: FileHandle) -> Data {
        #if canImport(ObjectiveC)
        return autoreleasepool { (try? handle.read(upToCount: 4 << 20)) ?? Data() }
        #else
        return (try? handle.read(upToCount: 4 << 20)) ?? Data()
        #endif
    }

    private func apply(_ event: AgentLogEvent, source: AgentUsageSource, horizon: String, result: inout ScanResult) {
        switch event {
        case .usage(let record):
            ingest(record, horizon: horizon, result: &result)
        case .limits(let limits):
            if let current = stored.limits[source.rawValue], current.observedAt > limits.observedAt { return }
            stored.limits[source.rawValue] = limits
        }
    }

    private func ingest(_ record: AgentUsageRecord, horizon: String, result: inout ScanResult) {
        let day = Self.dayKey(record.date)
        guard day >= horizon, stored.seen[record.key] == nil else { return }
        stored.seen[record.key] = day
        let bucketKey = [day, record.source.rawValue, record.model, record.project].joined(separator: "\u{1F}")
        var bucket = stored.buckets[bucketKey]
            ?? Bucket(day: day, source: record.source, model: record.model, project: record.project)
        bucket.tokens += record.tokens
        bucket.requests += 1
        if let cost = AgentPricing.cost(record) {
            bucket.costUSD += cost
        } else {
            bucket.unpricedTokens += record.tokens.total
        }
        stored.buckets[bucketKey] = bucket
        let source = record.source.rawValue
        stored.lastActivity[source] = max(stored.lastActivity[source] ?? .distantPast, record.date)
        result.newRecords += 1
    }

    // MARK: Reading

    /// The newest limits an agent wrote into its logs.
    func latestLimits(_ source: AgentUsageSource) -> AgentLogLimits? {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return stored.limits[source.rawValue]
    }

    func summary(_ source: AgentUsageSource, now: Date = Date()) -> AgentUsageSummary? {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        let buckets = stored.buckets.values.filter { $0.source == source }
        guard !buckets.isEmpty || stored.lastActivity[source.rawValue] != nil else { return nil }
        return AgentUsageSummary(source: source, buckets: Array(buckets), now: now,
                                 lastActivity: stored.lastActivity[source.rawValue],
                                 countingSince: stored.started, lastScan: stored.lastScan)
    }

    /// Forgets everything (Settings › AI Agents › Clear history).
    func clear() {
        lock.lock()
        defer { lock.unlock() }
        stored = Stored()
        loaded = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: Persistence

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(Stored.self, from: data),
              decoded.version == 1 else { return }
        stored = decoded
    }

    private func save() {
        let directory = fileURL.deletingLastPathComponent()
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(stored) else { return }
        if (try? data.write(to: fileURL, options: .atomic)) != nil {
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }

    // MARK: Days

    /// "2026-12-17" in the Mac's time zone.
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 0, month = parts.month ?? 0, day = parts.day ?? 0
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}

/// One agent's local token usage, ready to show.
struct AgentUsageSummary: Equatable, Sendable {
    struct Total: Equatable, Sendable {
        var tokens = AgentTokens()
        var requests = 0
        var costUSD = 0.0
        var unpricedTokens = 0

        /// Nothing in it has a verified price.
        var isUnpriced: Bool { tokens.total > 0 && unpricedTokens >= tokens.total }
        /// Some of it has no price: the estimate is a lower bound.
        var isPartlyPriced: Bool { unpricedTokens > 0 && unpricedTokens < tokens.total }

        mutating func add(_ bucket: AgentUsageArchive.Bucket) {
            tokens += bucket.tokens
            requests += bucket.requests
            costUSD += bucket.costUSD
            unpricedTokens += bucket.unpricedTokens
        }
    }

    struct Day: Equatable, Sendable, Identifiable {
        var id: String { day }
        var day: String
        var total: Total
    }

    struct Breakdown: Equatable, Sendable, Identifiable {
        var id: String { name }
        var name: String
        var total: Total
    }

    var source: AgentUsageSource
    var today = Total()
    var week = Total()
    var month = Total()
    /// The last 7 days, oldest first, including days without usage.
    var days: [Day] = []
    /// Last 30 days by model, largest first.
    var models: [Breakdown] = []
    /// Last 30 days by project folder, largest first (at most 5).
    var projects: [Breakdown] = []
    var lastActivity: Date?
    var countingSince: Date?
    var lastScan: Date?

    init(source: AgentUsageSource, buckets: [AgentUsageArchive.Bucket], now: Date,
         lastActivity: Date?, countingSince: Date?, lastScan: Date?, calendar: Calendar = .current) {
        self.source = source
        self.lastActivity = lastActivity
        self.countingSince = countingSince
        self.lastScan = lastScan
        let todayKey = AgentUsageArchive.dayKey(now, calendar: calendar)
        let dayKeys: [String] = (0..<30).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: now).map { AgentUsageArchive.dayKey($0, calendar: calendar) }
        }
        let weekKeys = Set(dayKeys.prefix(7))
        let monthKeys = Set(dayKeys)
        var perDay: [String: Total] = [:]
        var perModel: [String: Total] = [:]
        var perProject: [String: Total] = [:]
        for bucket in buckets {
            if bucket.day == todayKey { today.add(bucket) }
            if weekKeys.contains(bucket.day) { week.add(bucket); perDay[bucket.day, default: Total()].add(bucket) }
            if monthKeys.contains(bucket.day) {
                month.add(bucket)
                perModel[bucket.model.isEmpty ? "Unknown model" : bucket.model, default: Total()].add(bucket)
                if !bucket.project.isEmpty { perProject[bucket.project, default: Total()].add(bucket) }
            }
        }
        days = dayKeys.prefix(7).reversed().map { Day(day: $0, total: perDay[$0] ?? Total()) }
        models = perModel.map { Breakdown(name: $0.key, total: $0.value) }
            .sorted { $0.total.tokens.total > $1.total.tokens.total }
        projects = Array(perProject.map { Breakdown(name: $0.key, total: $0.value) }
            .sorted { $0.total.tokens.total > $1.total.tokens.total }.prefix(5))
    }
}
