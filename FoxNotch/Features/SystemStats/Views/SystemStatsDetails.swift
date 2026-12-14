import AppKit
import SwiftUI

/// The detail view of the selected section, below the overview.
struct DetailPane: View {
    let manager: SystemStatsManager

    var body: some View {
        Group {
            switch manager.section {
            case .performance: PerformanceDetail(manager: manager)
            case .thermals: ThermalsDetail(manager: manager)
            case .cooling: CoolingDetail(manager: manager)
            case .power: PowerDetail(manager: manager)
            case .network: NetworkDetail(manager: manager)
            case .storage: StorageDetail(manager: manager)
            }
        }
        .id(manager.section)
        .transition(.opacity.animation(.easeOut(duration: 0.18)))
    }
}

private let spacing = SystemStatsLayout.spacing

private struct BigValue: View {
    let text: String
    let value: Double
    var color: Color = Theme.primaryText
    var caption: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            StatNumber(text: text, value: value, size: 22, color: color)
            if let caption {
                Text(caption)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Performance

private struct PerformanceDetail: View {
    let manager: SystemStatsManager

    var body: some View {
        let snapshot = manager.snapshot
        HStack(spacing: spacing) {
            CPUPanel(cpu: snapshot?.cpu, info: snapshot?.cpuInfo, history: manager.cpuHistory.values)
            GPUPanel(gpu: snapshot?.gpu, history: manager.gpuHistory.values)
            ProcessesPanel(processes: snapshot?.processes)
        }
    }
}

private struct CPUPanel: View {
    let cpu: CPUStats?
    let info: CPUInfo?
    let history: [Double]

    var body: some View {
        StatPanel(title: "CPU", symbol: "cpu", tint: StatsPalette.cpu, trailing: coresText) {
            BigValue(text: StatsFormat.percent(cpu?.total), value: cpu?.total ?? 0, color: StatsPalette.load(cpu?.total ?? 0) == StatsPalette.normal ? Theme.primaryText : StatsPalette.load(cpu?.total ?? 0))
            Sparkline(values: history, tint: StatsPalette.cpu, maxValue: 1)
                .frame(height: 42)
            HStack(spacing: 8) {
                legend("User", cpu?.user, StatsPalette.cpu)
                legend("System", cpu?.system, StatsPalette.gpu)
                legend("Idle", cpu?.idle, Theme.tertiaryText)
            }
            CoreBars(cores: cpu?.cores ?? [])
                .frame(height: 26)
            if let load = cpu?.loadAverage {
                Text("Load \(load.map { String(format: "%.2f", $0) }.joined(separator: " · "))")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .monospacedDigit()
            }
        }
    }

    private var coresText: String? {
        guard let info else { return nil }
        if let p = info.performanceCores, let e = info.efficiencyCores { return "\(p)P + \(e)E cores" }
        return "\(info.logicalCores) cores"
    }

    private func legend(_ label: String, _ value: Double?, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text("\(label) \(StatsFormat.percent(value))")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

/// One bar per logical core, in kernel order.
private struct CoreBars: View {
    let cores: [Double]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            if cores.isEmpty {
                Text("Per-core usage after the next reading")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(Array(cores.enumerated()), id: \.offset) { _, value in
                GeometryReader { proxy in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(StatsPalette.track)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(LinearGradient(colors: [StatsPalette.cpu.opacity(0.6), StatsPalette.load(value) == StatsPalette.normal ? StatsPalette.cpu : StatsPalette.load(value)], startPoint: .bottom, endPoint: .top))
                            .frame(height: max(2, proxy.size.height * value))
                    }
                }
                // Snaps: ten bars animating on every noisy reading cost
                // more than the whole rest of the dashboard.
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Per-core usage")
        .accessibilityValue(cores.map { StatsFormat.percent($0) }.joined(separator: ", "))
    }
}

private struct GPUPanel: View {
    let gpu: GPUStats?
    let history: [Double]

    var body: some View {
        StatPanel(title: "GPU", symbol: "square.stack.3d.up.fill", tint: StatsPalette.gpu, trailing: gpu?.coreCount.map { "\($0) cores" }) {
            if gpu == nil, history.isEmpty {
                UnavailableNote(text: "This Mac's GPU driver doesn't publish utilisation.")
                Spacer(minLength: 0)
            } else {
                BigValue(text: StatsFormat.percent(gpu?.device), value: gpu?.device ?? 0, caption: "utilisation")
                Sparkline(values: history, tint: StatsPalette.gpu, maxValue: 1)
                    .frame(height: 42)
                StatRow(label: "Renderer", value: StatsFormat.percent(gpu?.renderer))
                StatRow(label: "Tiler", value: StatsFormat.percent(gpu?.tiler))
                StatRow(label: "GPU memory in use", value: StatsFormat.memory(gpu?.inUseMemory))
                Text("\(gpu?.model ?? "GPU") · shares unified memory")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
    }
}

private struct ProcessesPanel: View {
    let processes: ProcessStats?

    var body: some View {
        StatPanel(title: "Top processes", symbol: "list.bullet", tint: StatsPalette.cpu, trailing: processes.map { "\($0.processCount) running" }) {
            if let processes, !processes.top.isEmpty {
                VStack(spacing: 5) {
                    ForEach(processes.top) { process in
                        ProcessRow(process: process)
                    }
                }
                Spacer(minLength: 0)
                Text("Your processes only: macOS keeps the CPU time of \(processes.unreadableCount) system processes for admin tools.")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Spacer(minLength: 0)
                Text("Measuring…")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
        }
    }
}

private struct ProcessRow: View {
    let process: ProcessUsage

    var body: some View {
        HStack(spacing: 6) {
            ProcessIcon(pid: process.pid)
            Text(ProcessNames.display(process))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(String(format: "%.1f%%", process.cpu * 100))
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(process.cpu > 0.8 ? StatsPalette.warm : Theme.secondaryText)
        }
        .frame(height: 16)
    }
}

/// App icon for processes that are apps; a generic glyph otherwise.
private struct ProcessIcon: View {
    let pid: pid_t

    var body: some View {
        if let icon = ProcessNames.icon(for: pid) {
            Image(nsImage: icon)
        } else {
            Image(systemName: "gearshape")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 14, height: 14)
        }
    }
}

@MainActor
enum ProcessNames {
    /// Small pre-rendered app icons by process, so a redraw never
    /// rasterises a full-size icon. Cleared when it grows (processes come
    /// and go).
    private static var icons: [pid_t: NSImage?] = [:]

    static func icon(for pid: pid_t) -> NSImage? {
        if let cached = icons[pid] { return cached }
        if icons.count > 64 { icons.removeAll() }
        let small: NSImage? = NSRunningApplication(processIdentifier: pid)?.icon.map { icon in
            NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                icon.draw(in: rect)
                return true
            }
        }
        icons[pid] = small
        return small
    }

    /// Apps by their name as shown in the Dock; other processes by their
    /// executable name.
    static func display(_ process: ProcessUsage) -> String {
        NSRunningApplication(processIdentifier: process.pid)?.localizedName ?? process.name
    }
}

// MARK: - Thermals

private struct ThermalsDetail: View {
    let manager: SystemStatsManager

    var body: some View {
        let thermal = manager.snapshot?.thermal
        let pressure = thermal?.pressure ?? .nominal
        let status = TemperatureStatus(pressure)
        HStack(spacing: spacing) {
            StatPanel(title: "Thermal pressure", symbol: "gauge.with.dots.needle.33percent", tint: status.color) {
                HStack(spacing: 8) {
                    Image(systemName: status.symbol)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(status.color)
                        .shadow(color: status.color.opacity(0.6), radius: 6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(status.label)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                        StatusBadge(text: pressureName(pressure), color: status.color)
                    }
                }
                Text(pressureExplanation(pressure))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("macOS's own thermal level for the whole Mac.")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .animation(StatsMotion.value, value: pressure)

            let celsius = thermal?.batteryTemperature
            StatPanel(title: "Battery temperature", symbol: "battery.100", tint: celsius.map { TemperatureStatus(batteryCelsius: $0).color } ?? Theme.tertiaryText) {
                if let celsius {
                    let batteryStatus = TemperatureStatus(batteryCelsius: celsius)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        StatNumber(text: StatsFormat.temperature(celsius), value: celsius, size: 22)
                        StatusBadge(text: batteryStatus.label, color: batteryStatus.color, symbol: batteryStatus.symbol)
                    }
                    Sparkline(values: manager.batteryTemperatureHistory.values, tint: batteryStatus.color, minimumScale: 45)
                        .frame(height: 54)
                    Text("Read from the battery pack's own sensor.")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                } else {
                    Text("Unavailable")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                    UnavailableNote(text: "This Mac doesn't publish a battery temperature, or has no battery.")
                    Spacer(minLength: 0)
                }
            }

            StatPanel(title: "CPU · GPU temperature", symbol: "cpu", tint: Theme.tertiaryText) {
                Text("Unavailable")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                UnavailableNote(text: "Apple silicon reports chip temperatures only through private interfaces (the SMC and IOHIDEventSystem). FOXNOTCH uses public macOS APIs only, so it doesn't show them rather than guess.")
                Spacer(minLength: 0)
                Text("Thermal pressure shows when heat is slowing the Mac.")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func pressureName(_ pressure: ThermalPressure) -> String {
        switch pressure {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        }
    }

    private func pressureExplanation(_ pressure: ThermalPressure) -> String {
        switch pressure {
        case .nominal: "No heat-related limits on performance."
        case .fair: "Slightly elevated. macOS may start managing heat; you're unlikely to notice."
        case .serious: "macOS is reducing performance to cool the Mac down."
        case .critical: "Performance is heavily limited to cool the Mac down. Let it rest or improve airflow."
        }
    }
}

// MARK: - Cooling

private struct CoolingDetail: View {
    let manager: SystemStatsManager

    var body: some View {
        HStack(spacing: spacing) {
            StatPanel(title: "Fans", symbol: "fan", tint: StatsPalette.cool) {
                HStack(spacing: 8) {
                    Image(systemName: "fan")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(StatsPalette.cool)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Automatic")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                        StatusBadge(text: "Managed by macOS", color: StatsPalette.cool)
                    }
                }
                StatRow(label: "Fan speed (RPM)", value: "Unavailable", valueColor: Theme.tertiaryText)
                StatRow(label: "Speed %", value: "Unavailable", valueColor: Theme.tertiaryText)
                StatRow(label: "Manual control", value: "Not supported", valueColor: Theme.tertiaryText)
                Spacer(minLength: 0)
                Text("FOXNOTCH never touches fan control. macOS runs the fans automatically unless another fan utility has taken over.")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 230)

            StatPanel(title: "Why there's no fan slider", symbol: "info.circle", tint: Theme.purpleLight) {
                Text(manager.snapshot?.fans.unavailableReason ?? "")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text("On Apple silicon, fan speed can only be read or changed through the System Management Controller's private interface. Writing to it can override Apple's thermal protection, so FOXNOTCH neither reads nor changes it, and never shows a control that does nothing.")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("To see whether heat is slowing your Mac, check Thermals › Thermal pressure.")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Power

private struct PowerDetail: View {
    let manager: SystemStatsManager

    var body: some View {
        let power = manager.snapshot?.power
        HStack(spacing: spacing) {
            StatPanel(title: "Battery", symbol: "battery.75percent", tint: StatsPalette.normal) {
                if let power, power.hasBattery {
                    HStack(spacing: 10) {
                        BatteryGlyph(percent: power.percent, charging: power.isCharging, onAdapter: power.onAdapter, width: 44)
                        StatNumber(text: power.percent.map { "\($0)%" } ?? StatsFormat.unavailable, value: Double(power.percent ?? 0), size: 22)
                    }
                    StatusBadge(
                        text: PowerText.status(power),
                        color: power.isCharging || power.onAdapter ? StatsPalette.normal : StatsPalette.power,
                        symbol: power.isCharging ? "bolt.fill" : (power.onAdapter ? "powerplug.fill" : "battery.50percent")
                    )
                    StatRow(label: power.isCharging ? "Time to full" : "Time remaining", value: timeText(power))
                    StatRow(label: "Maximum capacity", value: power.maxCapacityPercent.map { "\($0)%" } ?? StatsFormat.unavailable)
                    StatRow(label: "Cycle count", value: power.cycleCount.map(String.init) ?? StatsFormat.unavailable)
                    if let condition = power.condition {
                        StatRow(label: "Condition", value: condition)
                    }
                    Spacer(minLength: 0)
                } else {
                    Text(power == nil ? "Reading…" : "No battery")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
            }

            StatPanel(title: "Power flow", symbol: "bolt.fill", tint: StatsPalette.power) {
                BigValue(text: StatsFormat.watts(power?.systemWatts), value: power?.systemWatts ?? 0, caption: "system load")
                StatRow(label: "Adapter input", value: power?.onAdapter == true ? StatsFormat.watts(power?.adapterInputWatts) : "Not connected")
                StatRow(
                    label: batteryFlowLabel(power),
                    value: StatsFormat.watts(power?.batteryWatts, signed: true),
                    valueColor: (power?.batteryWatts ?? 0) > 0.05 ? StatsPalette.normal : ((power?.batteryWatts ?? 0) < -0.05 ? StatsPalette.power : Theme.primaryText)
                )
                if let name = power?.adapterName ?? power?.adapterRatedWatts.map({ _ in "Power adapter" }) {
                    StatRow(label: name, value: power?.adapterRatedWatts.map { "rated \($0) W" } ?? "")
                }
                Spacer(minLength: 0)
                Text("System load and adapter input come from the Mac's power controller; battery is voltage × current.")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            StatPanel(title: "Power history", symbol: "chart.xyaxis.line", tint: StatsPalette.power, trailing: peakText) {
                Sparkline(values: manager.powerHistory.values, tint: StatsPalette.power, minimumScale: 20)
                    .frame(maxHeight: .infinity)
                HStack {
                    Text("Last \(historySpan)")
                    Spacer()
                    Text("Average \(StatsFormat.watts(average))")
                        .monospacedDigit()
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            }
        }
    }

    private var average: Double? {
        let values = manager.powerHistory.values
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private var peakText: String? {
        manager.powerHistory.values.max().map { "peak \(StatsFormat.watts($0))" }
    }

    private var historySpan: String {
        let seconds = Int(Double(max(1, manager.powerHistory.values.count - 1)) * manager.interval)
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
    }

    private func batteryFlowLabel(_ power: PowerStats?) -> String {
        guard let watts = power?.batteryWatts else { return "Battery" }
        if watts > 0.05 { return "Into battery" }
        if watts < -0.05 { return "From battery" }
        return "Battery (idle)"
    }

    private func timeText(_ power: PowerStats) -> String {
        if power.isCharging {
            return StatsFormat.duration(power.timeToFull) ?? "Calculating…"
        }
        if power.onAdapter { return "On adapter" }
        return StatsFormat.duration(power.timeToEmpty) ?? "Calculating…"
    }
}

// MARK: - Network

private struct NetworkDetail: View {
    let manager: SystemStatsManager

    var body: some View {
        let network = manager.snapshot?.network
        HStack(spacing: spacing) {
            StatPanel(title: "Connection", symbol: "network", tint: StatsPalette.download) {
                InterfacePicker(manager: manager, network: network)
                if let wifi = network?.wifi, network?.interface?.bsdName == wifi.interfaceName {
                    WiFiRows(wifi: wifi)
                } else if network?.interface != nil {
                    Text("Not a Wi-Fi interface.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer(minLength: 0)
            }

            StatPanel(title: "Speed", symbol: "arrow.up.arrow.down", tint: StatsPalette.download) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("DOWNLOAD").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(StatsPalette.download)
                        StatNumber(text: StatsFormat.rate(network?.downloadRate), value: network?.downloadRate ?? 0, size: 15)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("UPLOAD").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(StatsPalette.upload)
                        StatNumber(text: StatsFormat.rate(network?.uploadRate), value: network?.uploadRate ?? 0, size: 15)
                    }
                }
                ZStack {
                    Sparkline(values: manager.downloadHistory.values, tint: StatsPalette.download, minimumScale: 20_000)
                    Sparkline(values: manager.uploadHistory.values, tint: StatsPalette.upload, minimumScale: 20_000, filled: false)
                }
                .frame(maxHeight: .infinity)
            }

            StatPanel(title: "Data transferred", symbol: "arrow.left.arrow.right", tint: StatsPalette.download) {
                VStack(alignment: .leading, spacing: 8) {
                    totalRow("Downloaded", network?.totalDownloaded, StatsPalette.download, "arrow.down.circle.fill")
                    totalRow("Uploaded", network?.totalUploaded, StatsPalette.upload, "arrow.up.circle.fill")
                }
                Spacer(minLength: 0)
                Text("Totals for \(network?.interface?.displayName ?? "this interface") since it last connected (usually since the Mac started).")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func totalRow(_ label: String, _ bytes: UInt64?, _ tint: Color, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(label.uppercased())
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                Text(StatsFormat.file(bytes.map { Int64(clamping: $0) }))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
    }
}

private struct InterfacePicker: View {
    let manager: SystemStatsManager
    let network: NetworkStats?

    var body: some View {
        let interfaces = network?.interfaces ?? []
        Menu {
            Button {
                manager.preferredInterface = nil
            } label: {
                let primary = interfaces.first { $0.bsdName == network?.primaryInterface }?.displayName
                Text("Automatic\(primary.map { " (\($0))" } ?? "")")
            }
            if !interfaces.isEmpty { Divider() }
            ForEach(interfaces) { interface in
                Button("\(interface.displayName) — \(interface.bsdName)") {
                    manager.preferredInterface = interface.bsdName
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(network?.interface?.displayName ?? "No connection")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                if manager.preferredInterface == nil {
                    Text("Auto")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose which network interface to measure")
    }
}

private struct WiFiRows: View {
    let wifi: WiFiStats

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !wifi.poweredOn {
                StatRow(label: "Wi-Fi", value: "Off", valueColor: Theme.tertiaryText)
            } else if wifi.rssi == nil {
                StatRow(label: "Wi-Fi", value: "Not connected", valueColor: Theme.tertiaryText)
            } else {
                StatRow(label: "Network", value: wifi.ssid ?? "Name hidden", valueColor: wifi.ssid == nil ? Theme.tertiaryText : Theme.primaryText)
                HStack(spacing: 6) {
                    Text("Signal")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 4)
                    SignalBars(rssi: wifi.rssi)
                    Text(wifi.rssi.map { "\($0) dBm" } ?? StatsFormat.unavailable)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                }
                StatRow(label: "Link rate", value: wifi.transmitRate.map { "\(Int($0)) Mbit/s" } ?? StatsFormat.unavailable)
                StatRow(label: "Channel", value: wifi.channel.map(String.init) ?? StatsFormat.unavailable)
                if wifi.ssid == nil {
                    Text("macOS shows network names only to apps with Location access (FOXNOTCH Settings › Permissions).")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct SignalBars: View {
    let rssi: Int?

    var body: some View {
        // Common RSSI bands: ≥ -55 excellent, ≥ -67 good, ≥ -75 fair.
        let level = switch rssi ?? -100 {
        case (-55)...: 4
        case (-67)...: 3
        case (-75)...: 2
        case (-85)...: 1
        default: 0
        }
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<4) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(index < level ? StatsPalette.download : StatsPalette.track)
                    .frame(width: 3, height: CGFloat(4 + index * 2))
            }
        }
    }
}

// MARK: - Storage

private struct StorageDetail: View {
    let manager: SystemStatsManager

    var body: some View {
        let storage = manager.snapshot?.storage
        let memory = manager.snapshot?.memory
        HStack(spacing: spacing) {
            StatPanel(title: storage?.volumeName ?? "Startup disk", symbol: "internaldrive", tint: StatsPalette.storage) {
                HStack(spacing: 12) {
                    StatRing(value: storage?.usedFraction, tint: StatsPalette.storage, lineWidth: 7) {
                        VStack(spacing: 0) {
                            StatNumber(text: StatsFormat.percent(storage?.usedFraction), value: storage?.usedFraction ?? 0, size: 14)
                            Text("used").font(.system(size: 8.5, weight: .medium)).foregroundStyle(Theme.tertiaryText)
                        }
                    }
                    .frame(width: 70, height: 70)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AVAILABLE").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Theme.tertiaryText)
                        Text(StatsFormat.file(storage?.available))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text("of \(StatsFormat.file(storage?.total))")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer(minLength: 0)
                Text("Available includes space macOS can free up (purgeable), as Finder counts it.")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            StatPanel(title: "Memory", symbol: "memorychip", tint: StatsPalette.memory, trailing: memory.map { "\(StatsFormat.memory($0.total)) total" }) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    StatNumber(text: StatsFormat.memory(memory?.used), value: Double(memory?.used ?? 0), size: 18)
                    Text("used")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                    if let pressure = memory?.pressure {
                        StatusBadge(text: pressureLabel(pressure), color: pressureColor(pressure), symbol: "gauge.with.dots.needle.33percent")
                            .help("Memory pressure, as macOS reports it")
                    }
                }
                MemoryBar(memory: memory)
                    .frame(height: 8)
                VStack(spacing: 3) {
                    memoryRow("App memory", memory?.app, StatsPalette.memory)
                    memoryRow("Wired", memory?.wired, StatsPalette.cpu)
                    memoryRow("Compressed", memory?.compressed, StatsPalette.gpu)
                    memoryRow("Cached files", memory?.cached, StatsPalette.storage.opacity(0.6))
                }
                Spacer(minLength: 0)
            }

            StatPanel(title: "Swap", symbol: "arrow.triangle.2.circlepath", tint: StatsPalette.memory) {
                let used = memory?.swapUsed
                let total = memory?.swapTotal
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    StatNumber(text: StatsFormat.memory(used), value: Double(used ?? 0), size: 18)
                    Text("of \(StatsFormat.memory(total))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
                StatBar(value: total.flatMap { $0 > 0 ? Double(used ?? 0) / Double($0) : nil }, tint: StatsPalette.memory)
                Sparkline(values: manager.memoryHistory.values, tint: StatsPalette.memory, maxValue: 1)
                    .frame(maxHeight: .infinity)
                Text("Graph: memory used. macOS grows swap on demand when memory runs short.")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func memoryRow(_ label: String, _ bytes: UInt64?, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 7, height: 7)
            StatRow(label: label, value: StatsFormat.memory(bytes))
        }
    }

    private func pressureLabel(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: "Normal"
        case .warning: "High"
        case .critical: "Critical"
        }
    }

    private func pressureColor(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: StatsPalette.normal
        case .warning: StatsPalette.warm
        case .critical: StatsPalette.hot
        }
    }
}

/// Stacked bar: app, wired, compressed, cached, against total memory.
private struct MemoryBar: View {
    let memory: MemoryStats?

    var body: some View {
        GeometryReader { proxy in
            let total = Double(max(1, memory?.total ?? 1))
            let parts: [(UInt64, Color)] = [
                (memory?.app ?? 0, StatsPalette.memory),
                (memory?.wired ?? 0, StatsPalette.cpu),
                (memory?.compressed ?? 0, StatsPalette.gpu),
                (memory?.cached ?? 0, StatsPalette.storage.opacity(0.6)),
            ]
            HStack(spacing: 1) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Rectangle()
                        .fill(part.1)
                        .frame(width: max(0, proxy.size.width * min(1, Double(part.0) / total) - 1))
                }
                Spacer(minLength: 0)
            }
            .background(StatsPalette.track)
            .clipShape(Capsule())
        }
        .animation(StatsMotion.value, value: memory.map { StatsMotion.step(Double($0.used) / Double(max(1, $0.total))) })
    }
}
