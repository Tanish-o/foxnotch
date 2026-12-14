import SwiftUI

/// The System Stats dashboard: six overview cards (one per section), and
/// below them, when expanded, a section picker and that section's details.
/// Sampling runs only while this view is on screen.
struct SystemStatsDashboard: View {
    let manager: SystemStatsManager

    var body: some View {
        VStack(spacing: SystemStatsLayout.spacing) {
            OverviewGrid(manager: manager)
            if manager.showsDetails {
                VStack(spacing: SystemStatsLayout.spacing) {
                    SectionPicker(manager: manager)
                        .frame(height: SystemStatsLayout.pickerHeight)
                    DetailPane(manager: manager)
                        .frame(height: SystemStatsLayout.detailHeight)
                }
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .top)).animation(.smooth(duration: 0.3).delay(0.05)),
                    removal: .opacity.animation(.easeIn(duration: 0.12))
                ))
            }
            DashboardFooter(manager: manager)
                .frame(height: SystemStatsLayout.footerHeight)
        }
        .frame(width: SystemStatsLayout.contentWidth, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { manager.start() }
        .onDisappear { manager.stop() }
    }
}

private let detailsAnimation = Animation.spring(response: 0.38, dampingFraction: 0.84)

// MARK: - Overview

private struct OverviewGrid: View {
    let manager: SystemStatsManager

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: SystemStatsLayout.spacing), count: 3)
        LazyVGrid(columns: columns, spacing: SystemStatsLayout.spacing) {
            ForEach(StatsSection.allCases) { section in
                OverviewCard(manager: manager, section: section)
                    .frame(height: SystemStatsLayout.cardHeight)
            }
        }
    }
}

private struct OverviewCard: View {
    let manager: SystemStatsManager
    let section: StatsSection

    @State private var hovering = false

    var body: some View {
        let selected = manager.showsDetails && manager.section == section
        Button {
            withAnimation(detailsAnimation) { manager.toggleDetails(section) }
        } label: {
            StatPanel(title: section.title, symbol: section.symbol, tint: tint) {
                content
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.purple.opacity(selected ? 0.8 : (hovering ? 0.4 : 0)), lineWidth: selected ? 1 : 0.75)
            )
            .scaleEffect(hovering ? 1.015 : 1)
            .animation(.smooth(duration: 0.18), value: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .onHover { hovering = $0 }
        .help(selected ? "Hide details" : "\(section.title) details")
        .accessibilityLabel("\(section.title) details")
    }

    private var tint: Color {
        switch section {
        case .performance: StatsPalette.cpu
        case .thermals: TemperatureStatus(manager.snapshot?.thermal.pressure ?? .nominal).color
        case .cooling: StatsPalette.cool
        case .power: StatsPalette.power
        case .network: StatsPalette.download
        case .storage: StatsPalette.storage
        }
    }

    @ViewBuilder private var content: some View {
        let snapshot = manager.snapshot
        switch section {
        case .performance:
            HStack(spacing: 0) {
                MiniRing(label: "CPU", value: snapshot?.cpu?.total, tint: StatsPalette.cpu)
                Spacer(minLength: 0)
                MiniRing(label: "GPU", value: snapshot?.gpu?.device, tint: StatsPalette.gpu)
                Spacer(minLength: 0)
                MiniRing(label: "RAM", value: snapshot?.memory?.usedFraction, tint: StatsPalette.memory)
            }
            .padding(.horizontal, 6)

        case .thermals:
            let pressure = snapshot?.thermal.pressure ?? .nominal
            let status = TemperatureStatus(pressure)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: status.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(status.color)
                        .shadow(color: status.color.opacity(0.6), radius: 4)
                    Text(snapshot == nil ? "Reading…" : status.label)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.primaryText)
                        .contentTransition(.interpolate)
                }
                Text("Battery \(StatsFormat.temperature(snapshot?.thermal.batteryTemperature))")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                Text("CPU/GPU temp unavailable")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .animation(StatsMotion.value, value: pressure)

        case .cooling:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "fan")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StatsPalette.cool)
                    Text("Automatic")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.primaryText)
                }
                Text("Managed by macOS")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                Text("Fan speed not exposed")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }

        case .power:
            let power = snapshot?.power
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    BatteryGlyph(percent: power?.percent, charging: power?.isCharging ?? false, onAdapter: power?.onAdapter ?? false, width: 26)
                    StatNumber(text: power?.percent.map { "\($0)%" } ?? StatsFormat.unavailable, value: Double(power?.percent ?? 0), size: 15)
                }
                Text(PowerText.status(power))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    StatNumber(text: StatsFormat.watts(power?.systemWatts), value: power?.systemWatts ?? 0, size: 9.5, weight: .medium, color: Theme.tertiaryText)
                    Text("system power")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }

        case .network:
            let network = snapshot?.network
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    RateLabel(symbol: "arrow.down", value: network?.downloadRate, tint: StatsPalette.download)
                    RateLabel(symbol: "arrow.up", value: network?.uploadRate, tint: StatsPalette.upload)
                    Text(network?.interface?.displayName ?? "No connection")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                ZStack {
                    Sparkline(values: manager.downloadHistory.values, tint: StatsPalette.download, minimumScale: 20_000, lineWidth: 1.2)
                    Sparkline(values: manager.uploadHistory.values, tint: StatsPalette.upload, minimumScale: 20_000, lineWidth: 1.2, filled: false)
                }
                .frame(height: 36)
            }

        case .storage:
            let storage = snapshot?.storage
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(StatsFormat.file(storage?.available))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.primaryText)
                    Text("free")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
                StatBar(value: storage?.usedFraction, tint: StatsPalette.storage)
                Text("of \(StatsFormat.file(storage?.total)) · swap \(StatsFormat.memory(snapshot?.memory?.swapUsed))")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
    }
}

private struct MiniRing: View {
    let label: String
    let value: Double?
    let tint: Color

    var body: some View {
        VStack(spacing: 3) {
            StatRing(value: value, tint: tint, lineWidth: 4) {
                StatNumber(text: StatsFormat.percent(value), value: value ?? 0, size: 10)
            }
            .frame(width: 38, height: 38)
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
    }
}

private struct RateLabel: View {
    let symbol: String
    let value: Double?
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(tint)
            StatNumber(text: StatsFormat.rate(value), value: value ?? 0, size: 12)
        }
    }
}

// MARK: - Section picker

private struct SectionPicker: View {
    let manager: SystemStatsManager
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(StatsSection.allCases) { section in
                let selected = manager.section == section
                Button {
                    withAnimation(.smooth(duration: 0.28)) { manager.section = section }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: section.symbol).font(.system(size: 9.5, weight: .semibold))
                        Text(section.title).font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(selected ? Theme.primaryText : Theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Theme.purple.opacity(0.32))
                                .overlay(Capsule().stroke(Theme.purple.opacity(0.6), lineWidth: 0.5))
                                .matchedGeometryEffect(id: "section", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(IslandPressStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.wash(0.06)))
    }
}

// MARK: - Footer

private struct DashboardFooter: View {
    let manager: SystemStatsManager

    var body: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(detailsAnimation) { manager.toggleDetails() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(manager.showsDetails ? 180 : 0))
                    Text(manager.showsDetails ? "Less" : "More details")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(Theme.purpleLight)
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Capsule().fill(Theme.purple.opacity(0.16)))
                .contentShape(Capsule())
            }
            .buttonStyle(IslandPressStyle())

            Spacer()

            LiveIndicator(running: manager.isRunning && manager.snapshot != nil)

            Menu {
                ForEach(SystemStatsManager.intervals, id: \.self) { seconds in
                    Button {
                        manager.settings.statsRefreshInterval = seconds
                    } label: {
                        if seconds == manager.interval {
                            Label("Every \(Int(seconds)) s", systemImage: "checkmark")
                        } else {
                            Text("Every \(Int(seconds)) s")
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "timer").font(.system(size: 9, weight: .semibold))
                    Text("Every \(Int(manager.interval)) s").font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(Theme.secondaryText)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("How often System Stats takes a reading while it's open")
        }
    }
}

/// A steady dot, not a looping pulse: a repeating animation would redraw
/// the island every frame and cost more CPU than the readings themselves.
private struct LiveIndicator: View {
    let running: Bool

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(running ? StatsPalette.normal : Theme.tertiaryText)
                .frame(width: 5, height: 5)
                .shadow(color: running ? StatsPalette.normal.opacity(0.8) : .clear, radius: 2)
            Text(running ? "Live" : "Starting…")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
        }
        .animation(.smooth(duration: 0.3), value: running)
    }
}

