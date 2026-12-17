import AppKit
import Foundation
import Observation

/// What the dashboard asks the sampler for on one reading.
struct SystemStatsRequest {
    var includeProcesses: Bool
    var includeStorage: Bool
    var preferredInterface: String?
}

/// Runs every collector. Lives on the sampling queue only: collectors
/// keep their previous readings and are not thread-safe.
/// `@unchecked Sendable`: only ever touched on the manager's serial queue.
final class SystemStatsSampler: @unchecked Sendable {
    private let cpu = CPUCollector()
    private let processes = ProcessCollector()
    private let gpu = GPUCollector()
    private let memory = MemoryCollector()
    private let thermal = ThermalCollector()
    private let fans = FanCollector()
    private let power = PowerCollector()
    private let network = NetworkCollector()
    private let storage = StorageCollector()
    private var lastStorage: StorageStats?

    func sample(_ request: SystemStatsRequest) -> SystemStatsSnapshot {
        if request.includeStorage || lastStorage == nil { lastStorage = storage.sample() }
        let processStats: ProcessStats?
        if request.includeProcesses {
            processStats = processes.sample(limit: 5)
        } else {
            // Stale per-process times would give a wrong first rate later.
            processes.reset()
            processStats = nil
        }
        return SystemStatsSnapshot(
            date: Date(),
            cpu: cpu.sample(),
            cpuInfo: cpu.info,
            processes: processStats,
            gpu: gpu.sample(),
            memory: memory.sample(),
            thermal: thermal.sample(),
            fans: fans.sample(),
            power: power.sample(),
            network: network.sample(preferred: request.preferredInterface),
            storage: lastStorage
        )
    }

    /// Forgets previous readings, e.g. after the user picked another
    /// interface or the dashboard was closed for a while.
    func resetRates() {
        network.reset()
        processes.reset()
    }
}

enum StatsSection: String, CaseIterable, Identifiable {
    case performance, thermals, cooling, power, network, storage
    var id: String { rawValue }

    var title: String {
        switch self {
        case .performance: "Performance"
        case .thermals: "Thermals"
        case .cooling: "Cooling"
        case .power: "Power"
        case .network: "Network"
        case .storage: "Storage"
        }
    }

    var symbol: String {
        switch self {
        case .performance: "cpu"
        case .thermals: "thermometer.medium"
        case .cooling: "fan"
        case .power: "bolt.fill"
        case .network: "wifi"
        case .storage: "internaldrive"
        }
    }
}

/// Owns System Stats: starts sampling when the dashboard appears and stops
/// when it goes away, so nothing is read while it is closed. Collection
/// runs on a utility-QoS background queue with timer leeway (so macOS can
/// coalesce wake-ups); only the finished snapshot is published on the
/// main actor, and the UI only renders it.
@MainActor
@Observable
final class SystemStatsManager {
    private(set) var snapshot: SystemStatsSnapshot?
    private(set) var cpuHistory = StatHistory()
    private(set) var gpuHistory = StatHistory()
    private(set) var memoryHistory = StatHistory()
    private(set) var downloadHistory = StatHistory()
    private(set) var uploadHistory = StatHistory()
    private(set) var powerHistory = StatHistory()
    private(set) var batteryTemperatureHistory = StatHistory()

    /// The dashboard shows the detail pane below the overview.
    var showsDetails = false {
        didSet { if showsDetails != oldValue { sampleNow() } }
    }
    var section: StatsSection = .performance {
        didSet { if section != oldValue { sampleNow() } }
    }
    /// Interface the network numbers are for; nil follows the primary one.
    var preferredInterface: String? {
        didSet {
            guard preferredInterface != oldValue else { return }
            downloadHistory.removeAll()
            uploadHistory.removeAll()
            queue.async { [sampler] in sampler.resetRates() }
            sampleNow()
        }
    }

    let settings: AppSettings

    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private let queue = DispatchQueue(label: "com.foxnotch.system-stats", qos: .utility)
    @ObservationIgnored private let sampler = SystemStatsSampler()
    @ObservationIgnored private var samplesTaken = 0
    @ObservationIgnored private var lastSampleTime: Date?
    @ObservationIgnored private var inFlight = false

    static let intervals: [Double] = [1, 2, 5]

    init(settings: AppSettings) {
        self.settings = settings
        observeChanges({ [settings] in settings.statsRefreshInterval }) { [weak self] _ in
            self?.restartTimerIfRunning()
        }
        // Low Power Mode: half as many readings.
        observeChanges({ EnergyMonitor.shared.intervalScale }) { [weak self] _ in
            self?.restartTimerIfRunning()
        }
    }

    var interval: Double {
        let value = settings.statsRefreshInterval
        return Self.intervals.contains(value) ? value : 2
    }

    var isRunning: Bool { timer != nil }

    /// The dashboard appeared.
    func start() {
        viewers += 1
        guard viewers == 1 else { return }
        // After a long pause the graphs would join two distant moments.
        if let last = lastSampleTime, Date().timeIntervalSince(last) > max(30, interval * 10) {
            clearHistories()
            queue.async { [sampler] in sampler.resetRates() }
        }
        Log.app.debug("System Stats sampling started (every \(self.interval, privacy: .public) s)")
        startTimer()
    }

    /// The dashboard went away.
    func stop() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        stopAll()
    }

    /// The feature was switched off.
    func stopAll() {
        viewers = 0
        timer?.cancel()
        timer = nil
        Log.app.debug("System Stats sampling stopped")
    }

    func toggleDetails(_ section: StatsSection? = nil) {
        if let section, showsDetails, section != self.section {
            self.section = section
            return
        }
        if let section { self.section = section }
        showsDetails.toggle()
    }

    private func startTimer() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let interval = interval * EnergyMonitor.shared.intervalScale
        timer.schedule(
            deadline: .now(),
            repeating: .milliseconds(Int(interval * 1000)),
            leeway: .milliseconds(Int(interval * 100))
        )
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.sampleNow() }
        }
        timer.resume()
        self.timer = timer
    }

    private func restartTimerIfRunning() {
        guard timer != nil else { return }
        startTimer()
    }

    private func sampleNow() {
        guard timer != nil, !inFlight else { return }
        inFlight = true
        samplesTaken += 1
        let request = SystemStatsRequest(
            includeProcesses: showsDetails && section == .performance,
            // Disk space changes slowly: every 15th reading is plenty.
            includeStorage: samplesTaken % 15 == 1 || (showsDetails && section == .storage && samplesTaken % 5 == 1),
            preferredInterface: preferredInterface
        )
        queue.async { [sampler, weak self] in
            let snapshot = sampler.sample(request)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.publish(snapshot) }
            }
        }
    }

    private func publish(_ new: SystemStatsSnapshot, force: Bool = false) {
        inFlight = false
        guard timer != nil || force else { return }
        lastSampleTime = new.date
        cpuHistory.append(new.cpu?.total)
        gpuHistory.append(new.gpu?.device)
        memoryHistory.append(new.memory?.usedFraction)
        downloadHistory.append(new.network?.downloadRate)
        uploadHistory.append(new.network?.uploadRate)
        powerHistory.append(new.power?.systemWatts)
        batteryTemperatureHistory.append(new.thermal.batteryTemperature)
        snapshot = new
    }

    #if DEBUG
    /// Debug snapshots only: takes real readings synchronously (no timer),
    /// so a rendered dashboard shows this Mac's actual values.
    func debugTakeReadings(_ count: Int, every seconds: TimeInterval) {
        let request = SystemStatsRequest(includeProcesses: true, includeStorage: true, preferredInterface: preferredInterface)
        for index in 0..<count {
            if index > 0 { Thread.sleep(forTimeInterval: seconds) }
            publish(sampler.sample(request), force: true)
        }
    }
    #endif

    private func clearHistories() {
        cpuHistory.removeAll()
        gpuHistory.removeAll()
        memoryHistory.removeAll()
        downloadHistory.removeAll()
        uploadHistory.removeAll()
        powerHistory.removeAll()
        batteryTemperatureHistory.removeAll()
    }
}
