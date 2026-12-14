import Foundation
import IOKit.ps

/// The internal battery and power adapter, from IOKit power sources
/// (public, no permission).
struct PowerSnapshot: Equatable {
    var onAC: Bool
    var isCharging: Bool
    var isCharged: Bool
    /// 0...100.
    var percent: Int

    /// Reads the current state. Nil on Macs without a battery.
    static func read() -> PowerSnapshot? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description["Type"] as? String == "InternalBattery",
                  description["Is Present"] as? Bool ?? true
            else { continue }
            let current = description["Current Capacity"] as? Int ?? 0
            let max = description["Max Capacity"] as? Int ?? 100
            return PowerSnapshot(
                onAC: description["Power Source State"] as? String == "AC Power",
                isCharging: description["Is Charging"] as? Bool ?? false,
                isCharged: description["Is Charged"] as? Bool ?? false,
                percent: max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
            )
        }
        return nil
    }

    /// SF Symbol for the battery at this level.
    var batterySymbol: String {
        switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

/// Calls back whenever any power source changes (adapter, charging state,
/// a percent of charge). Event-driven via the IOKit run-loop source.
@MainActor
final class PowerSourceObserver {
    private var source: CFRunLoopSource?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let observer = Unmanaged<PowerSourceObserver>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { observer.onChange() }
        }, context)?.takeRetainedValue()
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    func invalidate() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        source = nil
    }
}
