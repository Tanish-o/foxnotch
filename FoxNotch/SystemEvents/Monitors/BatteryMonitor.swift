import Foundation

/// Low-battery warnings at 20%, 10% and 5% while on battery.
///
/// Each threshold warns once per discharge: it re-arms only after the Mac is
/// plugged in (or the charge climbs back above it). If the charge skips past
/// several thresholds at once (e.g. waking from sleep), only the lowest one
/// is shown. Nothing is shown at launch for a battery that is already low.
@MainActor
final class BatteryMonitor: SystemEventMonitor {
    let kind = SystemEventKind.battery

    /// Defaults; meant to become a setting later.
    nonisolated static let defaultThresholds = [20, 10, 5]

    private let thresholds: [Int]
    private var emit: ((SystemEvent) -> Void)?
    private var observer: PowerSourceObserver?
    private var warned: Set<Int> = []

    init(thresholds: [Int] = BatteryMonitor.defaultThresholds) {
        self.thresholds = thresholds.sorted(by: >)
    }

    func start(emit: @escaping (SystemEvent) -> Void) {
        self.emit = emit
        guard let now = PowerSnapshot.read() else { return }   // no battery
        // Already below a threshold at launch: count it as warned.
        if !now.onAC { warned = Set(thresholds.filter { now.percent <= $0 }) }
        observer = PowerSourceObserver { [weak self] in self?.check() }
    }

    func stop() {
        observer?.invalidate()
        observer = nil
        emit = nil
    }

    private func check() {
        guard let emit, let now = PowerSnapshot.read() else { return }
        if now.onAC {
            warned.removeAll()   // charging again: re-arm every threshold
            return
        }
        // Re-arm thresholds the charge has climbed clearly above.
        warned = warned.filter { now.percent <= $0 + 2 }

        let crossed = thresholds.filter { now.percent <= $0 && !warned.contains($0) }
        guard let lowest = crossed.min() else { return }
        warned.formUnion(thresholds.filter { now.percent <= $0 })

        let critical = lowest <= 10
        emit(SystemEvent(
            kind: .battery,
            key: "battery",
            priority: critical ? .criticalBattery : .lowBattery,
            symbol: critical ? "battery.0percent" : "battery.25percent",
            title: lowest <= 5 ? "Battery Critically Low" : "Low Battery",
            subtitle: lowest <= 5 ? "\(now.percent)% left · Connect power now" : "\(now.percent)% remaining",
            trailing: "\(now.percent)%",
            tone: critical ? .critical : .warning,
            animation: critical ? .pulse : .bounce,
            duration: critical ? 6 : 4.5,
            change: critical ? .criticalBattery(percent: now.percent) : .lowBattery(percent: now.percent)
        ))
    }
}
