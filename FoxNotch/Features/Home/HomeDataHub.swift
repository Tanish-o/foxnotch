import AppKit
import Foundation
import Observation
import SwiftUI

/// Now-playing information handed to the home screen by `AppDelegate`, so
/// the home feature never references the Music feature's types.
struct HomeMusic: Equatable {
    var title: String
    var artist: String
    var appName: String
    var isPlaying: Bool
    var artwork: NSImage?
}

struct HomeCalendarEvent: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var color: Color
}

enum HomeCalendarState: Equatable {
    /// The Calendar feature is switched off.
    case off
    case needsAccess
    case events([HomeCalendarEvent])
}

/// Read-only bridges to other parts of FOXNOTCH, set up in `AppDelegate`.
/// The closures read `@Observable` state, so widgets update by themselves.
struct HomeSources {
    var music: @MainActor () -> HomeMusic? = { nil }
    /// The Music feature is on (otherwise the widget says so).
    var musicEnabled: @MainActor () -> Bool = { false }
    var calendar: @MainActor () -> HomeCalendarState = { .off }
    var openCalendar: @MainActor () -> Void = {}
}

/// Live system readings for home screen widgets. Measures only what the
/// widgets on screen need, only while someone is looking: the expanded
/// home screen, the collapsed wings and the editor's preview each register
/// a demand while visible. Collection runs on a utility queue using the
/// shared collectors in `Metrics/`.
@MainActor
@Observable
final class HomeDataHub {
    private(set) var cpu: CPUStats?
    private(set) var gpu: GPUStats?
    private(set) var memory: MemoryStats?
    private(set) var thermal: ThermalStats?
    private(set) var power: PowerStats?
    private(set) var network: NetworkStats?
    private(set) var storage: StorageStats?
    private(set) var cpuHistory = StatHistory()
    private(set) var gpuHistory = StatHistory()
    private(set) var memoryHistory = StatHistory()
    private(set) var downloadHistory = StatHistory()
    private(set) var uploadHistory = StatHistory()
    /// Kinds of data read at least once: a nil value after that means
    /// macOS doesn't provide it, not that it's still loading.
    private(set) var measured: Set<HomeDataNeed> = []

    /// "Reading…" until the first reading, then "Not available".
    func pendingText(_ need: HomeDataNeed) -> String {
        measured.contains(need) ? "Not available" : "Reading…"
    }

    let sources: HomeSources

    @ObservationIgnored private var demands: [String: (needs: Set<HomeDataNeed>, interval: Double)] = [:]
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored fileprivate var activeNeeds: Set<HomeDataNeed> = []
    @ObservationIgnored private var activeInterval: Double = 0
    @ObservationIgnored private let queue = DispatchQueue(label: "com.foxnotch.home-data", qos: .utility)
    @ObservationIgnored fileprivate let sampler = HomeSampler()
    @ObservationIgnored private var inFlight = false

    init(sources: HomeSources) {
        self.sources = sources
        // Low Power Mode: half as many readings. Nobody can see the island
        // (displays asleep, screen saver, Mac locked): none at all.
        observeChanges({ EnergyMonitor.shared.intervalScale * (EnergyMonitor.shared.animationsRunning ? 1 : -1) }) { [weak self] _ in
            self?.reschedule(force: true)
        }
    }

    /// Registers (or replaces) what one visible view needs.
    func demand(_ key: String, needs: Set<HomeDataNeed>, interval: Double) {
        if needs.isEmpty {
            demands[key] = nil
        } else {
            demands[key] = (needs, interval)
        }
        reschedule()
    }

    func release(_ key: String) {
        demands[key] = nil
        reschedule()
    }

    func stopAll() {
        demands.removeAll()
        reschedule()
    }

    private func reschedule(force: Bool = false) {
        let energy = EnergyMonitor.shared
        let needs = energy.animationsRunning
            ? demands.values.reduce(into: Set<HomeDataNeed>()) { $0.formUnion($1.needs) }
            : []
        let interval = (demands.values.map(\.interval).min() ?? 0) * energy.intervalScale
        guard force || needs != activeNeeds || interval != activeInterval else { return }
        activeNeeds = needs
        activeInterval = interval
        timer?.cancel()
        timer = nil
        guard !needs.isEmpty else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(Int(interval * 1000)), leeway: .milliseconds(Int(interval * 100)))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.resume()
        self.timer = timer
    }

    private func sample() {
        guard !inFlight else { return }
        inFlight = true
        let needs = activeNeeds
        queue.async { [sampler, weak self] in
            let reading = sampler.sample(needs)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.publish(reading, needs: needs) }
            }
        }
    }

    fileprivate func publish(_ reading: HomeSampler.Reading, needs: Set<HomeDataNeed>, force: Bool = false) {
        if !force { inFlight = false }
        // A reading that arrives after everyone stopped looking is dropped.
        guard timer != nil || force else { return }
        // A value is assigned only when it changed: every assignment to an
        // observed property redraws the views reading it, even if equal.
        if needs.contains(.cpu) { if cpu != reading.cpu { cpu = reading.cpu }; cpuHistory.append(reading.cpu?.total) }
        if needs.contains(.gpu) { if gpu != reading.gpu { gpu = reading.gpu }; gpuHistory.append(reading.gpu?.device) }
        if needs.contains(.memory) { if memory != reading.memory { memory = reading.memory }; memoryHistory.append(reading.memory?.usedFraction) }
        if needs.contains(.thermal), thermal != reading.thermal { thermal = reading.thermal }
        if needs.contains(.power), power != reading.power { power = reading.power }
        if needs.contains(.network) {
            if network != reading.network { network = reading.network }
            downloadHistory.append(reading.network?.downloadRate)
            uploadHistory.append(reading.network?.uploadRate)
        }
        if needs.contains(.storage), let storage = reading.storage, storage != self.storage { self.storage = storage }
        if !measured.isSuperset(of: needs.subtracting([.storage])) {
            measured.formUnion(needs.subtracting([.storage]))
        }
        if reading.storageRead { measured.insert(.storage) }
    }
}

#if DEBUG
extension HomeDataHub {
    /// Snapshots and tests: takes readings synchronously, without a timer.
    func debugTakeReadings(_ needs: Set<HomeDataNeed>, count: Int, every interval: TimeInterval) {
        for index in 0..<count {
            if index > 0 { Thread.sleep(forTimeInterval: interval) }
            publish(sampler.sample(needs), needs: needs, force: true)
        }
    }

    var debugActiveNeeds: Set<HomeDataNeed> { activeNeeds }
}
#endif

/// Runs the needed collectors. Used only on the hub's serial queue.
final class HomeSampler: @unchecked Sendable {
    struct Reading {
        var cpu: CPUStats?
        var gpu: GPUStats?
        var memory: MemoryStats?
        var thermal: ThermalStats?
        var power: PowerStats?
        var network: NetworkStats?
        var storage: StorageStats?
        var storageRead = false
    }

    private let cpu = CPUCollector()
    private let gpu = GPUCollector()
    private let memory = MemoryCollector()
    private let thermal = ThermalCollector()
    private let power = PowerCollector()
    private let network = NetworkCollector()
    private let storage = StorageCollector()
    private var lastStorageRead: TimeInterval = 0

    func sample(_ needs: Set<HomeDataNeed>) -> Reading {
        var reading = Reading()
        if needs.contains(.cpu) { reading.cpu = cpu.sample() }
        if needs.contains(.gpu) { reading.gpu = gpu.sample() }
        if needs.contains(.memory) { reading.memory = memory.sample() }
        if needs.contains(.thermal) { reading.thermal = thermal.sample() }
        if needs.contains(.power) { reading.power = power.sample() }
        if needs.contains(.network) { reading.network = network.sample(preferred: nil) }
        // Disk space changes slowly and costs ~5 ms: once a minute.
        let now = ProcessInfo.processInfo.systemUptime
        if needs.contains(.storage), now - lastStorageRead > 60 || lastStorageRead == 0 {
            lastStorageRead = now
            reading.storage = storage.sample()
            reading.storageRead = true
        }
        return reading
    }
}

extension CompactItem {
    var needs: Set<HomeDataNeed> {
        switch self {
        case .none, .time, .date: []
        case .battery: [.power]
        case .cpu: [.cpu]
        case .memory: [.memory]
        case .network: [.network]
        case .temperature: [.thermal]
        }
    }
}

extension HomeLayout {
    /// Everything the layout's widgets read.
    @MainActor
    var dataNeeds: Set<HomeDataNeed> {
        widgets.reduce(into: Set<HomeDataNeed>()) { needs, widget in
            needs.formUnion(WidgetRegistry.definition(widget.kind)?.needs ?? [])
        }
    }
}
