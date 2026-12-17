import SwiftUI

/// Runs the system-event monitors and presents their events in the island.
///
/// - Starts and stops the monitors with FOXNOTCH itself; volume and
///   brightness also with their switches (FOXNOTCH handles those keys only
///   while it shows them).
/// - Applies the device settings of Settings › Notifications: muted
///   devices, disconnect banners, and how soon a device may show again.
///   Which kinds show, "Only critical alerts" and duplicate suppression are
///   decided for every banner by the island (`IslandNoticeFilter`).
/// - Hands events to the island's alert queue with a priority and a key.
///   The queue (`IslandController`) shows one at a time, lets a more
///   important one interrupt, updates a showing one in place when the same
///   key arrives again (volume held down), holds events while the island is
///   open, and returns to whatever was there before (music, idle) when done.
@MainActor
final class SystemEventManager {
    private let settings: AppSettings
    private weak var host: IslandHost?
    private var monitors: [SystemEventKind: SystemEventMonitor] = [:]
    private let keys = SystemKeyHandler()
    /// Checks for the Accessibility permission only while it is needed and
    /// missing (the user may grant it in System Settings at any time).
    private var permissionTimer: Timer?
    /// When each device last showed its connected / disconnected banner.
    private var lastDeviceBanner: [String: Date] = [:]
    /// The same device banner within this time is a duplicate, whatever
    /// the repeat setting.
    private static let deviceDuplicateWindow: TimeInterval = 8
    /// Hears every event as it happens, before the banner's on/off setting
    /// and de-duplication (FOX Companion, which has its own settings).
    var onEvent: ((SystemEvent) -> Void)?
    /// Kinds another listener needs watched even when their banners are off.
    var extraKinds: () -> Set<SystemEventKind> = { [] }

    init(settings: AppSettings, host: IslandHost) {
        self.settings = settings
        self.host = host
    }

    func start() {
        keys.onVolume = { [weak self] in
            (self?.monitors[.volume] as? VolumeMonitor)?.showCurrent()
        }
        keys.onBrightness = { [weak self] in
            (self?.monitors[.brightness] as? BrightnessMonitor)?.showCurrent()
        }
        sync()
        observeChanges({ [settings] in settings.replaceVolumeIndicator }) { [weak self] _ in self?.sync() }
        observeChanges({ [settings] in settings.replaceBrightnessIndicator }) { [weak self] _ in self?.sync() }
        observeChanges({ [settings] in [settings.isNoticeEnabled(.volume), settings.isNoticeEnabled(.brightness)] }) { [weak self] _ in self?.sync() }
        observeChanges({ [settings] in settings.isEnabled }) { [weak self] _ in self?.sync() }
        observeChanges({ [weak self] in self?.extraKinds() ?? [] }) { [weak self] _ in self?.sync() }
    }

    /// Starts monitors that should run and stops the rest.
    func sync() {
        for kind in SystemEventKind.allCases {
            let wanted = settings.isEnabled && (settings.isSystemEventEnabled(kind) || extraKinds().contains(kind))
            if wanted, monitors[kind] == nil {
                let monitor = Self.makeMonitor(kind)
                monitors[kind] = monitor
                monitor.start { [weak self] event in self?.post(event) }
                Log.app.info("System events: \(kind.rawValue, privacy: .public) on")
            } else if !wanted, let monitor = monitors[kind] {
                monitor.stop()
                monitors[kind] = nil
                Log.app.info("System events: \(kind.rawValue, privacy: .public) off")
            }
        }
        syncKeys()
    }

    /// FOXNOTCH handles the volume / brightness keys (so macOS shows no
    /// indicator of its own) when those events and their "only in FOXNOTCH"
    /// settings are on and macOS has granted Accessibility.
    private func syncKeys() {
        keys.handlesVolume = settings.isEnabled && settings.isSystemEventEnabled(.volume) && settings.replaceVolumeIndicator
        keys.handlesBrightness = settings.isEnabled && settings.isSystemEventEnabled(.brightness)
            && settings.replaceBrightnessIndicator && DisplayBrightness.isAvailable
        let wanted = keys.handlesVolume || keys.handlesBrightness
        guard wanted else {
            keys.stop()
            permissionTimer?.invalidate()
            permissionTimer = nil
            return
        }
        if keys.start() {
            permissionTimer?.invalidate()
            permissionTimer = nil
            return
        }
        // Not allowed yet: ask once per install, then wait for the grant.
        Permissions.requestAccessibilityOnce()
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncKeys() }
        }
        permissionTimer?.tolerance = 0.5
    }

    private static func makeMonitor(_ kind: SystemEventKind) -> SystemEventMonitor {
        switch kind {
        case .volume: VolumeMonitor()
        case .brightness: BrightnessMonitor()
        case .power: PowerMonitor()
        case .battery: BatteryMonitor()
        case .wifi: WiFiMonitor()
        case .bluetooth: BluetoothMonitor()
        }
    }

    func post(_ event: SystemEvent, now: Date = Date()) {
        guard settings.isEnabled else { return }
        // A muted device is quiet everywhere: no banner, no fox greeting.
        // It is still monitored; unmuting it takes effect at once.
        if let device = event.device, settings.isDeviceMuted(id: device.id) { return }
        // Listeners (FOX Companion) hear every event, whatever the banner
        // switches say: switching a banner off never stops monitoring.
        onEvent?(event)
        guard let host, !isHiddenDeviceBanner(event, now: now) else { return }

        host.enqueueAlert(IslandAlert(
            featureID: nil,
            duration: event.duration,
            contentHeight: SystemEventView.contentHeight,
            content: AnyView(SystemEventView(event: event)),
            priority: event.priority.rawValue,
            key: "system.\(event.key)",
            isTransient: event.isTransient,
            updatesOnly: event.isFollowUp,
            notice: event.notice,
            isCritical: event.isCritical,
            // Device banners have their own repeat setting (below), so the
            // island's unchanged-state check doesn't apply to them.
            signature: event.device == nil ? "\(event.title)|\(event.subtitle ?? "")" : nil
        ))
    }

    /// Device banners the user's device settings hide: disconnections (if
    /// switched off) and a device showing the same banner again sooner than
    /// "Show the same device again" allows.
    private func isHiddenDeviceBanner(_ event: SystemEvent, now: Date) -> Bool {
        guard let device = event.device, let connected = event.deviceConnected else { return false }
        if !connected, !settings.showDeviceDisconnects { return true }
        // Only banners the user's switches let through count as shown.
        let notice = event.notice
        if !settings.isNoticeEnabled(notice) || settings.onlyCriticalNotices { return true }
        let key = "\(device.id)|\(connected)"
        let interval = max(settings.deviceRepeatInterval.rawValue, Self.deviceDuplicateWindow)
        if let last = lastDeviceBanner[key], now.timeIntervalSince(last) < interval { return true }
        lastDeviceBanner[key] = now
        return false
    }
}
