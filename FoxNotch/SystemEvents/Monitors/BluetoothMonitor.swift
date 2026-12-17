import Foundation
import IOBluetooth

/// Bluetooth devices connecting and disconnecting.
///
/// Uses IOBluetooth's public connect notifications (and a disconnect
/// notification per device). macOS asks for Bluetooth permission the first
/// time this runs; without it, no events arrive. Each device is tracked by
/// its address, so several devices never mix up their events. Shows only
/// the device's name and a fitting icon.
///
/// Quiet cases: devices already connected at launch, and a quick
/// disconnect-reconnect of the same device (e.g. AirPods switching), which
/// shows nothing.
@MainActor
final class BluetoothMonitor: NSObject, SystemEventMonitor {
    let kind = SystemEventKind.bluetooth

    private var emit: ((SystemEvent) -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var pendingDisconnects: [String: Task<Void, Never>] = [:]
    private var startedAt = Date()

    /// Connect notifications also fire for devices already connected when
    /// registering; those arrive in this window and aren't shown.
    private static let launchQuietPeriod: TimeInterval = 3
    /// A disconnect that is undone within this time is a blip, not news.
    private static let flapWindow: TimeInterval = 2.5

    func start(emit: @escaping (SystemEvent) -> Void) {
        self.emit = emit
        startedAt = Date()
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceConnected(_:device:))
        )
    }

    func stop() {
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
        pendingDisconnects.values.forEach { $0.cancel() }
        pendingDisconnects.removeAll()
        emit = nil
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? device.nameOrAddress ?? UUID().uuidString
        disconnectNotifications[address]?.unregister()
        disconnectNotifications[address] = device.register(
            forDisconnectNotification: self,
            selector: #selector(deviceDisconnected(_:device:))
        )

        if let pending = pendingDisconnects.removeValue(forKey: address) {
            // It came straight back: neither event is worth showing.
            pending.cancel()
            return
        }
        guard Date().timeIntervalSince(startedAt) > Self.launchQuietPeriod else { return }
        emit?(event(for: device, address: address, connected: true))
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? device.nameOrAddress ?? UUID().uuidString
        disconnectNotifications.removeValue(forKey: address)?.unregister()
        let event = event(for: device, address: address, connected: false)
        pendingDisconnects[address]?.cancel()
        pendingDisconnects[address] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.flapWindow))
            guard let self, !Task.isCancelled else { return }
            self.pendingDisconnects[address] = nil
            self.emit?(event)
        }
    }

    private func event(for device: IOBluetoothDevice, address: String, connected: Bool) -> SystemEvent {
        let name = device.name ?? "Bluetooth device"
        return SystemEvent(
            kind: .bluetooth,
            key: "bluetooth.\(address)",
            priority: .connection,
            symbol: Self.symbol(for: device, name: name),
            title: name,
            subtitle: connected ? "Connected" : "Disconnected",
            tone: .normal,
            animation: connected ? .bounce : .none,
            duration: 2.6,
            change: connected ? .deviceConnected(name: name) : .deviceDisconnected(name: name),
            device: Self.device(device, address: address, name: name)
        )
    }

    static func device(_ device: IOBluetoothDevice, address: String, name: String) -> SystemEventDevice {
        SystemEventDevice(id: address, name: name,
                          isPhoneOrComputer: isPhoneOrComputer(classMajor: device.deviceClassMajor, name: name))
    }

    /// Bluetooth class 0x02 is a phone, 0x01 a computer (Macs, and iPads,
    /// which report themselves as computers). The name covers devices that
    /// report no class.
    nonisolated static func isPhoneOrComputer(classMajor: UInt32, name: String) -> Bool {
        if classMajor == 0x01 || classMajor == 0x02 { return true }
        let lower = name.lowercased()
        return ["iphone", "ipad", "macbook", "imac", "mac mini", "mac studio", "mac pro"].contains { lower.contains($0) }
    }

    /// Devices paired with this Mac, for the mute list in Settings ›
    /// Notifications. Public IOBluetooth API, under the Bluetooth
    /// permission FOXNOTCH already asks for to show these events.
    static func pairedDevices() -> [SystemEventDevice] {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return devices.compactMap { device in
            guard let address = device.addressString else { return nil }
            let name = device.name ?? device.nameOrAddress ?? "Bluetooth device"
            return Self.device(device, address: address, name: name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// An icon from the device's Bluetooth class (and its name for AirPods).
    static func symbol(for device: IOBluetoothDevice, name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }

        let major = device.deviceClassMajor
        let minor = device.deviceClassMinor
        switch major {
        case 0x04:   // audio / video
            switch minor {
            case 0x05, 0x0A: return "hifispeaker.fill"   // loudspeaker, portable audio
            case 0x08: return "car.fill"                  // car audio
            default: return "headphones"                  // headset, headphones, hands-free
            }
        case 0x05:   // peripheral
            if minor & 0x10 != 0 { return "keyboard" }
            if minor & 0x20 != 0 { return "computermouse.fill" }
            if minor & 0x0F == 0x01 || minor & 0x0F == 0x02 { return "gamecontroller.fill" }
            return "keyboard"
        case 0x02: return "iphone"                        // phone
        case 0x01: return "laptopcomputer"                // computer
        default: return "dot.radiowaves.left.and.right"
        }
    }
}
