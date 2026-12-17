import CoreServices
import Foundation

/// Follows agent tasks from their session records (`AgentTurnTracker`,
/// `OpenCodeTurnReader`), driven by file-system events.
///
/// - FSEvents on the agents' own log folders (public CoreServices API): a
///   log that grows is read from where the last read stopped.
/// - While a turn is open, a light 3-second check as well, because FSEvents
///   can hold back events for a file that is being appended to.
/// - With nothing open and nothing written, no timer runs at all.
///
/// All reading happens on a private serial queue; events reach the owner on
/// the main thread.
final class AgentTaskLogWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "\(AppIdentity.bundleID).agent-task-logs", qos: .utility)
    private let tracker: AgentTurnTracker
    private let openCode: OpenCodeTurnReader
    private var stream: FSEventStreamRef?
    /// The folders the stream watches; a log folder created later (a first
    /// install) restarts it.
    private var watchedRoots: Set<String> = []
    private var poll: DispatchSourceTimer?
    private var polling = false
    /// 1, or 2 in Low Power Mode: the safety-net poll runs half as often
    /// (file events still arrive at once).
    private var pollScale: Double = 1
    private var running = false
    private let deliver: @Sendable ([AgentHookEvent]) -> Void

    static let pollInterval: TimeInterval = 3
    /// OpenCode's folder (its database and write-ahead log).
    static var openCodeFolder: URL { OpenCodeUsageReader.databaseURL.deletingLastPathComponent() }

    init(deliver: @escaping @Sendable ([AgentHookEvent]) -> Void) {
        tracker = AgentTurnTracker(roots: AgentTurnTracker.standardRoots)
        openCode = OpenCodeTurnReader()
        self.deliver = deliver
    }

    func start(summaries: Bool) {
        queue.async { [self] in
            guard !running else { return }
            running = true
            tracker.summaries = summaries
            let events = tracker.start() + openCode.update()
            send(events)
            watch()
            syncPolling()
        }
    }

    func stop() {
        queue.async { [self] in
            running = false
            unwatch()
            poll?.cancel()
            poll = nil
            polling = false
        }
    }

    func setPollScale(_ scale: Double) {
        queue.async { [self] in
            guard scale != pollScale else { return }
            pollScale = scale
            guard polling else { return }
            polling = false
            poll?.cancel()
            poll = nil
            syncPolling()
        }
    }

    func setSummaries(_ on: Bool) {
        queue.async { [self] in tracker.summaries = on }
    }

    /// Open sessions per agent (for the Claude process check).
    func openSessions(_ reply: @escaping @Sendable ([(agent: TaskAgent, session: String)]) -> Void) {
        queue.async { [self] in reply(tracker.openSessions) }
    }

    // MARK: Events

    private func send(_ events: [AgentHookEvent]) {
        guard !events.isEmpty else { return }
        let deliver = deliver
        DispatchQueue.main.async { deliver(events) }
    }

    private func changed(_ paths: [String], rescan: Bool = false) {
        guard running else { return }
        if tracker.existingRoots.contains(where: { !watchedRoots.contains($0.url.path) }) {
            // Not from inside the stream's own callback.
            queue.async { [self] in
                guard running else { return }
                unwatch()
                watch()
            }
        }
        let openCodePrefix = Self.openCodeFolder.path
        let logPaths = paths.filter { !$0.hasPrefix(openCodePrefix) }
        var events = rescan ? tracker.update() : logPaths.isEmpty ? [] : tracker.update(paths: logPaths)
        if paths.contains(where: { $0.hasPrefix(openCodePrefix) && $0.contains("opencode.db") }) {
            events += openCode.update()
        }
        send(events)
        syncPolling()
    }

    private func tick() {
        guard running else { return }
        var events = tracker.update(discoverNew: false)
        if openCode.hasWorkingSessions { events += openCode.update() }
        send(events)
        syncPolling()
    }

    private func syncPolling() {
        let wanted = running && (tracker.hasOpenTurns || openCode.hasWorkingSessions)
        guard wanted != polling else { return }
        polling = wanted
        if wanted {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            let interval = Self.pollInterval * pollScale
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(Int(interval * 250)))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            poll = timer
        } else {
            poll?.cancel()
            poll = nil
        }
    }

    // MARK: FSEvents

    private func unwatch() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        watchedRoots = []
    }

    private func watch() {
        watchedRoots = Set(tracker.existingRoots.map(\.url.path))
        var paths = tracker.existingRoots.map(\.url.path)
        if FileManager.default.fileExists(atPath: Self.openCodeFolder.path) { paths.append(Self.openCodeFolder.path) }
        // A folder that doesn't exist yet: its parent, so a first install is noticed.
        for root in tracker.roots where !FileManager.default.fileExists(atPath: root.url.path) {
            let parent = root.url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: parent.path) { paths.append(parent.path) }
        }
        paths = Array(Set(paths)).sorted()
        guard !paths.isEmpty else { return }

        // The stream holds the watcher while it exists.
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<AgentTaskLogWatcher>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<AgentTaskLogWatcher>.fromOpaque(info).release()
            },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let watcher = Unmanaged<AgentTaskLogWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = (unsafeBitCast(eventPaths, to: NSArray.self) as? [String]) ?? []
            // Events macOS dropped or coalesced: look at everything recent.
            let lost = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                                               | kFSEventStreamEventFlagKernelDropped)
            let rescan = (0..<count).contains { eventFlags[$0] & lost != 0 }
            watcher.changed(Array(paths.prefix(count)), rescan: rescan)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                                             | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(nil, callback, &context, paths as CFArray,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else { return }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }
}
