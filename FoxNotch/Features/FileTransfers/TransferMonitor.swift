import Foundation
import Observation

/// One download seen in the watched folder.
struct FileTransfer: Identifiable, Equatable {
    enum State: Equatable {
        case active
        /// No growth for a while: paused, waiting, or stuck.
        case stalled
        case completed
        /// The partial file disappeared without a finished file: cancelled
        /// or failed (the folder alone can't tell which).
        case stopped
    }

    let id = UUID()
    var partialURL: URL
    /// The name the file will have when done.
    var finalName: String
    /// Which browser's partial format this is.
    var source: String
    var bytes: Int64 = 0
    /// Total size, only when the downloading app published it (NSProgress).
    var expectedBytes: Int64?
    /// Fraction published by the downloading app, if any.
    var publishedFraction: Double?
    /// Bytes per second, measured from the file growing.
    var speed: Double?
    var state: State = .active
    var firstSeen = Date()
    var lastGrowth = Date()
    var endedAt: Date?

    var finalURL: URL { partialURL.deletingLastPathComponent().appendingPathComponent(finalName) }

    var isRunning: Bool { state == .active || state == .stalled }

    /// Progress 0...1, only when the total is truly known.
    var fraction: Double? {
        if state == .completed { return 1 }
        if let publishedFraction { return min(max(publishedFraction, 0), 1) }
        if let expectedBytes, expectedBytes > 0 { return min(Double(bytes) / Double(expectedBytes), 1) }
        return nil
    }

    /// Seconds left, only with a known total and a measured speed.
    var eta: TimeInterval? {
        guard state == .active, let speed, speed > 1, let expectedBytes, expectedBytes > bytes else { return nil }
        return Double(expectedBytes - bytes) / speed
    }
}

/// Watches one folder (default ~/Downloads) for in-progress downloads:
///
/// - The folder itself is watched with a `DispatchSource` vnode source,
///   which fires only when entries are added, removed or renamed. No polling
///   while nothing downloads.
/// - Partial files are recognised by the browsers' own conventions:
///   `.crdownload` (Chrome, Edge, Brave, Arc), `.download` bundles
///   (Safari), `.part` (Firefox), `.opdownload` (Opera).
/// - While a download runs, its size is sampled once a second for speed.
///   The total size is used only when the downloading app publishes it
///   through `NSProgress` file progress (public Foundation API, the same
///   one Finder uses for its progress bars). Otherwise progress is
///   indeterminate. No total is ever guessed.
/// - When the partial file goes away: a finished file with the final name
///   means completed; nothing means stopped (cancelled or failed).
@MainActor
@Observable
final class TransferMonitor {
    private(set) var transfers: [FileTransfer] = []
    var selectedID: UUID?
    private(set) var folder: URL?
    private(set) var accessError: String?

    @ObservationIgnored var onFinished: ((FileTransfer) -> Void)?

    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var sampler: Task<Void, Never>?
    @ObservationIgnored private var rescanTask: Task<Void, Never>?
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?
    @ObservationIgnored private var progressSubscriber: Any?
    @ObservationIgnored private var progressObservations: [String: NSKeyValueObservation] = [:]
    /// Published progress by file path, kept until the matching transfer appears.
    @ObservationIgnored private var published: [String: (fraction: Double?, total: Int64?)] = [:]
    /// Partial files already present when watching started, ignored unless
    /// they start growing (leftovers from old, interrupted downloads).
    @ObservationIgnored private var baseline: [String: Int64] = [:]
    @ObservationIgnored private var baselineUntil = Date.distantPast

    static let partialExtensions: [String: String] = [
        "crdownload": "Chromium browser",
        "download": "Safari",
        "part": "Firefox",
        "opdownload": "Opera",
    ]
    private static let stallAfter: TimeInterval = 30
    private static let keepEnded: TimeInterval = 120

    var running: [FileTransfer] { transfers.filter(\.isRunning) }

    var selected: FileTransfer? {
        transfers.first { $0.id == selectedID } ?? running.first ?? transfers.first
    }

    // MARK: Lifecycle

    func start(folder: URL) {
        stop()
        self.folder = folder
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else {
            accessError = "FOXNOTCH can't read \(folder.lastPathComponent). Allow access to the folder in System Settings › Privacy & Security › Files and Folders."
            Log.app.error("Transfers: can't open the watched folder (\(errno, privacy: .public))")
            return
        }
        accessError = nil
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRescan() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source

        // Existing partial files: remember them, show them only if they grow.
        baseline = [:]
        for (url, _) in partialItems() {
            baseline[url.path] = Self.size(of: url)
        }
        baselineUntil = Date().addingTimeInterval(20)
        if !baseline.isEmpty { startSampling() }

        subscribeToProgress(folder)
    }

    func stop() {
        source?.cancel()
        source = nil
        sampler?.cancel()
        sampler = nil
        rescanTask?.cancel()
        cleanupTask?.cancel()
        if let progressSubscriber { Progress.removeSubscriber(progressSubscriber) }
        progressSubscriber = nil
        progressObservations.removeAll()
        published.removeAll()
        baseline.removeAll()
        transfers.removeAll()
        folder = nil
    }

    func dismiss(_ id: UUID) {
        transfers.removeAll { $0.id == id && !$0.isRunning }
    }

    // MARK: Scanning

    private func scheduleRescan() {
        rescanTask?.cancel()
        rescanTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled else { return }
            self.rescan()
        }
    }

    /// Partial-download items in the folder, with their format.
    private func partialItems() -> [(URL, String)] {
        guard let folder else { return [] }
        let items: [URL]
        do {
            items = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            if accessError != nil { accessError = nil }
        } catch {
            // Usually macOS privacy (Files and Folders) not granted yet.
            let message = "FOXNOTCH can't read \(folder.lastPathComponent). Allow access in System Settings › Privacy & Security › Files and Folders."
            if accessError != message { accessError = message }
            return []
        }
        return items.compactMap { url in
            let ext = url.pathExtension.lowercased()
            guard let source = Self.partialExtensions[ext] else { return nil }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            // Safari's partial download is a bundle; a plain ".download" file isn't one.
            if ext == "download", !isDirectory { return nil }
            return (url, source)
        }
    }

    private func rescan() {
        let items = partialItems()
        let present = Set(items.map { $0.0.path })

        // New partial files.
        for (url, source) in items where !transfers.contains(where: { $0.partialURL.path == url.path && $0.isRunning }) {
            if let size = baseline[url.path], Self.size(of: url) == size { continue }
            baseline[url.path] = nil
            var transfer = FileTransfer(partialURL: url, finalName: url.deletingPathExtension().lastPathComponent, source: source)
            transfer.bytes = Self.size(of: url)
            applyPublished(to: &transfer)
            transfers.insert(transfer, at: 0)
            if selectedID == nil || !(transfers.first { $0.id == selectedID }?.isRunning ?? false) {
                selectedID = transfer.id
            }
        }

        // Partial files that went away: check the outcome a moment later
        // (browsers rename "Unconfirmed 123.crdownload" to the real name, and
        // finish the final file just after removing the partial one).
        let gone = transfers.filter { $0.isRunning && !present.contains($0.partialURL.path) }
        if !gone.isEmpty {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                self?.resolve(gone.map(\.id))
            }
        }
        baseline = baseline.filter { present.contains($0.key) }
        if !running.isEmpty { startSampling() }
    }

    private func resolve(_ ids: [UUID]) {
        for id in ids {
            guard let index = transfers.firstIndex(where: { $0.id == id }), transfers[index].isRunning else { continue }
            var transfer = transfers[index]
            if FileManager.default.fileExists(atPath: transfer.partialURL.path) { continue }
            let finalSize = Self.size(of: transfer.finalURL)
            if FileManager.default.fileExists(atPath: transfer.finalURL.path), finalSize > 0 {
                transfer.state = .completed
                transfer.bytes = finalSize
            } else if transfers.contains(where: { $0.id != id && $0.isRunning && $0.source == transfer.source
                                             && $0.firstSeen.timeIntervalSinceNow > -5 }) {
                // Renamed into a new partial file just now: same download.
                transfers.remove(at: index)
                continue
            } else {
                transfer.state = .stopped
            }
            transfer.speed = nil
            transfer.endedAt = Date()
            transfers[index] = transfer
            onFinished?(transfer)
        }
        scheduleCleanup()
    }

    private func scheduleCleanup() {
        cleanupTask?.cancel()
        cleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.keepEnded + 1))
            guard let self, !Task.isCancelled else { return }
            let cutoff = Date().addingTimeInterval(-Self.keepEnded)
            self.transfers.removeAll { !$0.isRunning && ($0.endedAt ?? .distantFuture) < cutoff }
            if self.transfers.contains(where: { !$0.isRunning }) { self.scheduleCleanup() }
        }
    }

    // MARK: Sampling (only while something downloads)

    private func startSampling() {
        guard sampler == nil else { return }
        sampler = Task { @MainActor [weak self] in
            var last = Date()
            while !Task.isCancelled {
                // Every second (2 in Low Power Mode); speed uses the real
                // elapsed time, so leeway doesn't skew it.
                let interval = EnergyMonitor.shared.intervalScale
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval / 5))
                guard let self, !Task.isCancelled else { return }
                let now = Date()
                self.sample(elapsed: now.timeIntervalSince(last))
                last = now
                let watchingBaseline = !self.baseline.isEmpty && now < self.baselineUntil
                if self.running.isEmpty && !watchingBaseline {
                    self.sampler = nil
                    return
                }
            }
        }
    }

    private func sample(elapsed: TimeInterval) {
        // A leftover partial file that starts growing is a resumed download.
        if !baseline.isEmpty {
            for (path, size) in baseline where Self.size(of: URL(fileURLWithPath: path)) != size {
                baseline[path] = -1
            }
            if baseline.values.contains(-1) {
                baseline = baseline.filter { $0.value != -1 }
                rescan()
            }
        }
        let now = Date()
        for index in transfers.indices where transfers[index].isRunning {
            var transfer = transfers[index]
            let size = Self.size(of: transfer.partialURL)
            let delta = size - transfer.bytes
            if delta > 0 {
                let instant = Double(delta) / max(elapsed, 0.2)
                transfer.speed = transfer.speed.map { $0 * 0.7 + instant * 0.3 } ?? instant
                transfer.lastGrowth = now
                transfer.state = .active
            } else if now.timeIntervalSince(transfer.lastGrowth) > Self.stallAfter {
                transfer.state = .stalled
                transfer.speed = nil
            } else if let speed = transfer.speed {
                transfer.speed = speed * 0.7
            }
            transfer.bytes = max(size, transfer.bytes)
            applyPublished(to: &transfer)
            if transfer != transfers[index] { transfers[index] = transfer }
        }
    }

    // MARK: Published progress (NSProgress file progress)

    private func subscribeToProgress(_ folder: URL) {
        progressSubscriber = Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
            guard let url = progress.fileURL else { return nil }
            let path = url.standardizedFileURL.path
            let observation = progress.observe(\.fractionCompleted, options: [.initial]) { progress, _ in
                let total = progress.totalUnitCount
                let fraction = progress.isIndeterminate || total <= 0 ? nil : progress.fractionCompleted
                // Byte totals only for file progress, whose units are bytes.
                let bytes = progress.kind == .file && total > 0 ? total : nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.publish(path: path, fraction: fraction, total: bytes) }
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.progressObservations[path] = observation }
            }
            return {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.progressObservations[path] = nil
                        self?.published[path] = nil
                    }
                }
            }
        }
    }

    private func publish(path: String, fraction: Double?, total: Int64?) {
        published[path] = (fraction, total)
        for index in transfers.indices where transfers[index].isRunning {
            var transfer = transfers[index]
            applyPublished(to: &transfer)
            if transfer != transfers[index] { transfers[index] = transfer }
        }
    }

    private func applyPublished(to transfer: inout FileTransfer) {
        let paths = [transfer.partialURL.standardizedFileURL.path, transfer.finalURL.standardizedFileURL.path]
        guard let info = paths.lazy.compactMap({ self.published[$0] }).first else { return }
        transfer.publishedFraction = info.fraction
        transfer.expectedBytes = info.total
    }

    // MARK: Sizes

    /// Size of a file, or the total of a bundle's files (Safari).
    nonisolated static func size(of url: URL) -> Int64 {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            return ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        }
        var total: Int64 = 0
        if let enumerator = manager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in enumerator {
                total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }
}
