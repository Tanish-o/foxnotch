import AppKit
import SwiftUI

extension FeatureID {
    static let transfers = FeatureID("transfers")
}

/// File transfers: downloads in progress in ~/Downloads (or a chosen
/// folder), with real progress only when the downloading app publishes it.
/// AirDrop and app uploads aren't visible through public APIs, so they
/// aren't shown.
@MainActor
final class FileTransferFeature: IslandFeature {
    let id = FeatureID.transfers
    let title = "Transfers"
    let symbolName = "arrow.down.circle"
    let summary = "Downloads in progress in your Downloads folder (or one you choose): progress when known, speed, and a brief note when done. Asks for folder access."
    let expandedContentHeight: CGFloat = 150

    let monitor = TransferMonitor()
    private let settings: AppSettings
    private let activities: ActivityManager
    private var isActive = false
    private var liveShown = false

    var badgeCount: Int { monitor.running.count }

    init(settings: AppSettings, activities: ActivityManager) {
        self.settings = settings
        self.activities = activities
        observeChanges({ [monitor] in monitor.running.isEmpty }) { [weak self] _ in
            self?.updateLiveActivity()
        }
        observeChanges({ [settings] in settings.transfersFolderPath }) { [weak self] _ in
            guard let self, self.isActive else { return }
            self.monitor.start(folder: self.settings.transfersFolderURL)
        }
    }

    func activate(host: IslandHost) {
        isActive = true
        monitor.onFinished = { [weak self] transfer in self?.finished(transfer) }
        monitor.start(folder: settings.transfersFolderURL)
    }

    func deactivate() {
        isActive = false
        monitor.stop()
        liveShown = false
        activities.setLive(nil, for: id)
    }

    func makeExpandedView() -> AnyView {
        AnyView(TransfersExpandedView(monitor: monitor))
    }

    private func updateLiveActivity() {
        guard isActive else { return }
        let shouldShow = !monitor.running.isEmpty
        guard shouldShow != liveShown else { return }
        liveShown = shouldShow
        activities.setLive(shouldShow ? LiveActivity(
            priority: ActivityPriority.transfer,
            leadingWidth: 48,
            trailingWidth: 48,
            leading: AnyView(TransferCompactLeading(monitor: monitor)),
            trailing: AnyView(TransferCompactTrailing(monitor: monitor)),
            indicator: .downloads
        ) : nil, for: id)
    }

    private func finished(_ transfer: FileTransfer) {
        let done = transfer.state == .completed
        activities.flash(ActivityHighlight(
            feature: id,
            key: "transfer.\(transfer.id.uuidString)",
            priority: ActivityPriority.transferFinished,
            symbol: done ? "checkmark.circle.fill" : "xmark.circle.fill",
            title: done ? "Download complete" : "Download stopped",
            subtitle: transfer.finalName,
            trailing: done ? TransferFormat.bytes(transfer.bytes) : "Cancelled or failed",
            tone: done ? .positive : .warning,
            duration: 3,
            notice: .downloads
        ))
    }
}

enum TransferFormat {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func speed(_ value: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file) + "/s"
    }

    static func eta(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "\(Int(seconds.rounded())) s left" }
        if seconds < 3600 { return "\(Int((seconds / 60).rounded())) min left" }
        return String(format: "%.1f h left", seconds / 3600)
    }
}
