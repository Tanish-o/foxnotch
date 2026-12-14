import Foundation

/// Power adapter connected / disconnected, charging started / paused, and
/// fully charged.
///
/// Raw power-source notifications arrive in bursts (adapter first, the
/// charging flag a moment later), so changes are settled for a moment and
/// then compared with the last state that was shown: plugging in shows one
/// "Power Connected · Charging · 54%", not two banners.
@MainActor
final class PowerMonitor: SystemEventMonitor {
    let kind = SystemEventKind.power

    private var emit: ((SystemEvent) -> Void)?
    private var observer: PowerSourceObserver?
    private var last: PowerSnapshot?
    private var settleTask: Task<Void, Never>?
    private var lastAdapterEvent = Date.distantPast

    func start(emit: @escaping (SystemEvent) -> Void) {
        self.emit = emit
        last = PowerSnapshot.read()
        guard last != nil else { return }   // no battery: nothing to report
        observer = PowerSourceObserver { [weak self] in self?.scheduleCheck() }
    }

    func stop() {
        observer?.invalidate()
        observer = nil
        settleTask?.cancel()
        emit = nil
    }

    private func scheduleCheck() {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func check() {
        guard let emit, let now = PowerSnapshot.read(), let before = last else { return }
        last = now

        if now.onAC != before.onAC {
            lastAdapterEvent = Date()
            emit(now.onAC ? connected(now) : disconnected(now))
            return
        }
        guard now.onAC else { return }
        // Right after plugging in, the flags settle; the connect banner
        // already said what's happening.
        let sincePlug = Date().timeIntervalSince(lastAdapterEvent)

        if now.isCharged, !before.isCharged {
            emit(event(now, title: "Fully Charged", subtitle: "\(now.percent)% · On power adapter",
                       symbol: "battery.100percent.bolt", tone: .positive, change: .fullyCharged))
        } else if now.isCharging, !before.isCharging, sincePlug > 5 {
            emit(event(now, title: "Charging", subtitle: "\(now.percent)%",
                       symbol: "battery.100percent.bolt", tone: .positive))
        } else if !now.isCharging, before.isCharging, !now.isCharged, sincePlug > 5 {
            // macOS pauses charging (optimized charging, charge limit, heat).
            emit(event(now, title: "Charging Paused", subtitle: "\(now.percent)% · On power adapter",
                       symbol: now.batterySymbol, tone: .normal))
        }
    }

    private func connected(_ state: PowerSnapshot) -> SystemEvent {
        let status = state.isCharged ? "Fully charged" : (state.isCharging ? "Charging" : "Not charging")
        return event(state, title: "Power Connected", subtitle: "\(status) · \(state.percent)%",
                     symbol: "battery.100percent.bolt", tone: .positive, change: .chargerConnected(percent: state.percent))
    }

    private func disconnected(_ state: PowerSnapshot) -> SystemEvent {
        event(state, title: "Power Disconnected", subtitle: "On battery · \(state.percent)%",
              symbol: state.batterySymbol, tone: state.percent <= 10 ? .warning : .normal,
              change: .chargerDisconnected(percent: state.percent))
    }

    private func event(_ state: PowerSnapshot, title: String, subtitle: String, symbol: String, tone: SystemEvent.Tone,
                       change: SystemEvent.Change? = nil) -> SystemEvent {
        SystemEvent(
            kind: .power,
            key: "power",
            priority: .power,
            symbol: symbol,
            title: title,
            subtitle: subtitle,
            trailing: "\(state.percent)%",
            tone: tone,
            duration: 3,
            change: change
        )
    }
}
