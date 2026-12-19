import AppKit
import SwiftUI

// MARK: - Collapsed

/// A download arrow inside a ring: filled to the progress when it's known,
/// a slowly turning arc when it isn't.
struct TransferRing: View {
    var fraction: Double?
    var size: CGFloat
    var stalled = false

    var body: some View {
        ZStack {
            Circle().stroke(Theme.wash(0.15), lineWidth: 2)
            if let fraction {
                Circle()
                    .trim(from: 0, to: max(fraction, 0.02))
                    .stroke(Theme.purpleLight, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: fraction)
            } else if !stalled {
                // Indeterminate: SwiftUI drives the rotation, no timer.
                SpinningArc()
            }
            Image(systemName: stalled ? "pause.fill" : "arrow.down")
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(stalled ? Theme.secondaryText : Theme.primaryText)
        }
        .frame(width: size, height: size)
    }
}

/// A quarter arc turning continuously, for unknown progress.
/// Holds still with Reduce Motion or while nobody can see the island (a
/// repeating animation would keep the GPU busy).
private struct SpinningArc: View {
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spins = !reduceMotion && EnergyMonitor.shared.animationsRunning
        Circle()
            .trim(from: 0, to: 0.25)
            .stroke(Theme.purpleLight, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(turning ? .linear(duration: 1.4).repeatForever(autoreverses: false) : .default, value: turning)
            .onAppear { turning = spins }
            .onChange(of: spins) { _, value in turning = value }
    }
}

struct TransferCompactLeading: View {
    let monitor: TransferMonitor

    var body: some View {
        let transfer = monitor.running.first { $0.id == monitor.selectedID } ?? monitor.running.first
        HStack(spacing: 0) {
            TransferRing(fraction: transfer?.fraction, size: 20, stalled: transfer?.state == .stalled)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Download in progress")
    }
}

struct TransferCompactTrailing: View {
    let monitor: TransferMonitor

    var body: some View {
        let running = monitor.running
        let transfer = running.first { $0.id == monitor.selectedID } ?? running.first
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Text(text(transfer, count: running.count))
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
        }
        .padding(.trailing, 10)
    }

    private func text(_ transfer: FileTransfer?, count: Int) -> String {
        if count > 1 { return "×\(count)" }
        guard let transfer else { return "" }
        if let fraction = transfer.fraction { return "\(Int(fraction * 100))%" }
        return ByteCountFormatter.string(fromByteCount: transfer.bytes, countStyle: .file)
            .replacingOccurrences(of: " ", with: "")
    }
}

// MARK: - Expanded

struct TransfersExpandedView: View {
    let monitor: TransferMonitor

    var body: some View {
        if let error = monitor.accessError {
            IslandMessageView(symbol: "folder.badge.questionmark", title: "No folder access", message: error,
                              actionTitle: "Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
            }
        } else if monitor.transfers.isEmpty {
            IslandMessageView(
                symbol: "arrow.down.circle",
                title: "No downloads right now",
                message: "Downloads in \(monitor.folder?.lastPathComponent ?? "Downloads") appear here. AirDrop and app uploads aren't visible to other apps on macOS."
            )
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let transfer = monitor.selected {
                    TransferDetail(transfer: transfer) { monitor.dismiss(transfer.id) }
                }
                if monitor.transfers.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(monitor.transfers) { transfer in
                                TransferChip(transfer: transfer, isSelected: monitor.selected?.id == transfer.id) {
                                    monitor.selectedID = transfer.id
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
        }
    }
}

private struct TransferDetail: View {
    let transfer: FileTransfer
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            TransferRing(fraction: transfer.fraction, size: 34, stalled: transfer.state == .stalled)
                .opacity(transfer.isRunning ? 1 : 0)
                .overlay {
                    if !transfer.isRunning {
                        Image(systemName: transfer.state == .completed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(transfer.state == .completed ? ActivityTone.positive.color : ActivityTone.warning.color)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(transfer.finalName)
                    .font(Theme.Font.compactTitle)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ProgressBar(fraction: transfer.fraction, active: transfer.isRunning)
                Text(status)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            if transfer.state == .completed {
                IslandIconButton(symbol: "magnifyingglass", size: 11, frame: 24, tint: Theme.secondaryText, help: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([transfer.finalURL])
                }
            }
            if !transfer.isRunning {
                IslandIconButton(symbol: "xmark", size: 10, frame: 24, tint: Theme.secondaryText, help: "Clear", action: dismiss)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised))
    }

    private var status: String {
        switch transfer.state {
        case .completed:
            return "Done · \(TransferFormat.bytes(transfer.bytes))"
        case .stopped:
            return "Stopped (cancelled or failed) · \(transfer.source)"
        case .stalled:
            return "\(TransferFormat.bytes(transfer.bytes)) · no data for a while (paused or waiting)"
        case .active:
            var parts: [String] = []
            if let expected = transfer.expectedBytes {
                parts.append("\(TransferFormat.bytes(transfer.bytes)) of \(TransferFormat.bytes(expected))")
            } else {
                parts.append(TransferFormat.bytes(transfer.bytes))
                if transfer.fraction == nil { parts.append("size unknown") }
            }
            if let fraction = transfer.fraction { parts.append("\(Int(fraction * 100))%") }
            if let speed = transfer.speed { parts.append(TransferFormat.speed(speed)) }
            if let eta = transfer.eta { parts.append(TransferFormat.eta(eta)) }
            return parts.joined(separator: " · ")
        }
    }
}

private struct ProgressBar: View {
    var fraction: Double?
    var active: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                if let fraction {
                    Capsule()
                        .fill(LinearGradient(colors: [Theme.purple, Theme.purpleLight], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(geo.size.width * fraction, 4))
                        .animation(.easeOut(duration: 0.4), value: fraction)
                } else if active {
                    // Indeterminate: a short segment sweeping across.
                    Capsule()
                        .fill(Theme.purpleLight.opacity(0.8))
                        .frame(width: geo.size.width * 0.25)
                        .phaseAnimator([false, true]) { view, end in
                            view.offset(x: end ? geo.size.width * 0.75 : 0)
                        } animation: { _ in .easeInOut(duration: 1.1) }
                }
            }
        }
        .frame(height: 5)
    }
}

private struct TransferChip: View {
    let transfer: FileTransfer
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                Text(transfer.finalName)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 110)
            }
            .foregroundStyle(isSelected ? Theme.purpleLight : Theme.secondaryText)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(isSelected ? Theme.purple.opacity(0.28) : Theme.raised))
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle())
    }

    private var icon: String {
        switch transfer.state {
        case .active: "arrow.down"
        case .stalled: "pause.fill"
        case .completed: "checkmark"
        case .stopped: "xmark"
        }
    }
}
