import AppKit
import Observation

/// What FOXNOTCH knows about the Mac's energy situation, so animations,
/// samplers and background timers can do less when it matters.
///
/// Everything here is event-driven (no polling):
/// - Low Power Mode: `ProcessInfo.isLowPowerModeEnabled` and its
///   `NSProcessInfoPowerStateDidChange` notification (public API, macOS 12+).
/// - Nobody can see the island: displays asleep, the screen saver running,
///   or the session switched away / locked (NSWorkspace and the screen
///   saver's distributed notifications).
///
/// Views read `animationsRunning` / `frameRate(_:)` in their bodies (it is
/// `@Observable`, so they update when it changes); non-view code reads
/// `intervalScale` or listens with `observeChanges`.
@MainActor
@Observable
final class EnergyMonitor {
    static let shared = EnergyMonitor()

    /// macOS Low Power Mode is on.
    private(set) var isLowPowerModeOn = false
    /// Displays asleep, screen saver on, or this session isn't the active one.
    private(set) var isUnseen = false
    /// Settings › System Performance › "Save energy in Low Power Mode".
    var followsLowPowerMode = true

    /// Low Power Mode is on and FOXNOTCH follows it.
    var isSaving: Bool { followsLowPowerMode && isLowPowerModeOn }

    /// False while nobody can see the island: continuous animations stop
    /// and show a still frame.
    var animationsRunning: Bool { !isUnseen }

    /// The frame rate an animation should use: as designed, or half of it
    /// (never under `floor`) while saving energy.
    func frameRate(_ normal: Double, floor: Double = 4) -> Double {
        isSaving ? max(floor, normal / 2) : normal
    }

    /// Multiplier for refresh and sampling intervals: 1, or 2 while saving energy.
    var intervalScale: Double { isSaving ? 2 : 1 }

    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var screensAsleep = false
    @ObservationIgnored private var sessionInactive = false
    @ObservationIgnored private var screenSaverOn = false

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        isLowPowerModeOn = ProcessInfo.processInfo.isLowPowerModeEnabled
        // Posted on an arbitrary thread.
        observe(NotificationCenter.default, .NSProcessInfoPowerStateDidChange) { monitor in
            monitor.isLowPowerModeOn = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.screensAsleep = true; $0.updateUnseen() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.screensAsleep = false; $0.updateUnseen() }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true; $0.updateUnseen() }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false; $0.updateUnseen() }
        // A wake from system sleep always means someone is back.
        observe(workspace, NSWorkspace.didWakeNotification) { monitor in
            monitor.screensAsleep = false
            monitor.screenSaverOn = false
            monitor.updateUnseen()
        }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screensaver.didstart")) { $0.screenSaverOn = true; $0.updateUnseen() }
        observe(distributed, Notification.Name("com.apple.screensaver.didstop")) { $0.screenSaverOn = false; $0.updateUnseen() }
        Log.app.info("Energy: Low Power Mode \(self.isLowPowerModeOn ? "on" : "off", privacy: .public)")
    }

    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers.removeAll()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ handler: @escaping @MainActor (EnergyMonitor) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self)
            }
        }
        observers.append((center, token))
    }

    private func updateUnseen() {
        let unseen = screensAsleep || sessionInactive || screenSaverOn
        guard unseen != isUnseen else { return }
        isUnseen = unseen
        Log.app.info("Energy: island \(unseen ? "unseen, animations paused" : "visible again", privacy: .public)")
    }

    #if DEBUG
    /// Self-tests only.
    func debugSet(lowPower: Bool? = nil, unseen: Bool? = nil) {
        if let lowPower { isLowPowerModeOn = lowPower }
        if let unseen { isUnseen = unseen }
    }
    #endif
}

/// One shared, coarse clock for FOXNOTCH's slow background checks (every
/// tens of seconds or more), instead of a separate timer per service.
///
/// A single dispatch timer with generous leeway wakes the app once for all
/// of them, so the system can batch the wake-up with others. It runs only
/// while something is registered, and its intervals double while
/// `EnergyMonitor` is saving energy.
@MainActor
final class CoarseClock {
    static let shared = CoarseClock()

    private struct Job {
        var interval: TimeInterval
        var due: Date
        let action: @MainActor () -> Void
    }

    /// The clock's resolution: jobs fire within this of their due time.
    static let tick: TimeInterval = 15

    private var jobs: [String: Job] = [:]
    private var timer: DispatchSourceTimer?

    private init() {}

    /// Runs `action` about every `interval` seconds (at least `tick`),
    /// replacing any job with the same key. The first run is one interval
    /// from now.
    func schedule(_ key: String, every interval: TimeInterval, action: @escaping @MainActor () -> Void) {
        let interval = max(interval, Self.tick)
        jobs[key] = Job(interval: interval, due: Date().addingTimeInterval(interval * EnergyMonitor.shared.intervalScale), action: action)
        updateTimer()
    }

    func cancel(_ key: String) {
        guard jobs.removeValue(forKey: key) != nil else { return }
        updateTimer()
    }

    private func updateTimer() {
        if jobs.isEmpty {
            timer?.cancel()
            timer = nil
        } else if timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + Self.tick, repeating: Self.tick, leeway: .seconds(Int(Self.tick / 3)))
            timer.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.fire() }
            }
            timer.resume()
            self.timer = timer
        }
    }

    private func fire(now: Date = Date()) {
        let scale = EnergyMonitor.shared.intervalScale
        for key in Array(jobs.keys) {
            // A second of slack, so a tick landing just before a job is
            // due doesn't hold it back a whole tick.
            guard var job = jobs[key], job.due <= now.addingTimeInterval(1) else { continue }
            job.due = now.addingTimeInterval(job.interval * scale)
            jobs[key] = job
            job.action()
        }
    }

    #if DEBUG
    var debugJobCount: Int { jobs.count }
    var debugTimerRunning: Bool { timer != nil }
    func debugFire(at date: Date) { fire(now: date) }
    #endif
}
