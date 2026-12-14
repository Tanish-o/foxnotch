import AppKit
import CoreWLAN
import Network

/// Wi-Fi connected, disconnected, reconnected, and turned off.
///
/// The connection state comes from the Network framework (`NWPathMonitor`
/// on the Wi-Fi interface): public, event-driven, no permission. The
/// network name comes from CoreWLAN, which macOS only reveals to apps the
/// user has allowed Location access; without it the banner simply says
/// "Wi-Fi Connected". FOXNOTCH never asks for Location by itself (there's an
/// opt-in button in Settings › Permissions). The name is shown, never stored
/// or logged.
///
/// Brief drops are ignored (the state must hold for a moment), nothing is
/// shown at launch, and the reconnect after waking from sleep is not shown.
@MainActor
final class WiFiMonitor: SystemEventMonitor {
    let kind = SystemEventKind.wifi

    private var emit: ((SystemEvent) -> Void)?
    private var pathMonitor: NWPathMonitor?
    private var observers: [NSObjectProtocol] = []

    /// Last state that was settled (shown or silently accepted).
    private var connected: Bool?
    private var settleTask: Task<Void, Never>?
    private var lastDisconnectShown: Date?
    private var quietUntil = Date.distantPast

    private static let settleDelay: TimeInterval = 1.5
    private static let reconnectWindow: TimeInterval = 120

    func start(emit: @escaping (SystemEvent) -> Void) {
        self.emit = emit
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self] path in
            let isUp = path.status == .satisfied
            Task { @MainActor in self?.update(isUp) }
        }
        monitor.start(queue: DispatchQueue(label: "com.foxnotch.wifi", qos: .utility))
        pathMonitor = monitor

        // Sleeping drops Wi-Fi and waking brings it back; neither is news.
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.quietUntil = .distantFuture }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.quietUntil = Date().addingTimeInterval(15) }
        })
    }

    func stop() {
        pathMonitor?.cancel()
        pathMonitor = nil
        settleTask?.cancel()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
        emit = nil
    }

    private func update(_ isUp: Bool) {
        // First report: the state at launch, shown to no one.
        guard let connected else {
            self.connected = isUp
            return
        }
        settleTask?.cancel()
        guard isUp != connected else { return }
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.settleDelay))
            guard !Task.isCancelled else { return }
            self?.settle(isUp)
        }
    }

    private func settle(_ isUp: Bool) {
        connected = isUp
        guard let emit, Date() >= quietUntil else { return }

        if isUp {
            let reconnect = lastDisconnectShown.map { Date().timeIntervalSince($0) < Self.reconnectWindow } ?? false
            lastDisconnectShown = nil
            let name = CWWiFiClient.shared().interface()?.ssid()
            emit(SystemEvent(
                kind: .wifi,
                key: "wifi",
                priority: .connection,
                symbol: "wifi",
                title: reconnect ? "Wi-Fi Reconnected" : "Wi-Fi Connected",
                subtitle: name ?? "Connected to a network",
                animation: .connecting,
                duration: 2.6
            ))
        } else {
            let poweredOff = CWWiFiClient.shared().interface()?.powerOn() == false
            lastDisconnectShown = poweredOff ? nil : Date()
            emit(SystemEvent(
                kind: .wifi,
                key: "wifi",
                priority: .connection,
                symbol: "wifi.slash",
                title: poweredOff ? "Wi-Fi Off" : "Wi-Fi Disconnected",
                subtitle: poweredOff ? "Wi-Fi was turned off" : "No Wi-Fi connection",
                tone: poweredOff ? .normal : .warning,
                duration: 2.6
            ))
        }
    }
}
