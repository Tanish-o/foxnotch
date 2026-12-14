import SwiftUI

extension FeatureID {
    static let systemStats = FeatureID("systemStats")
}

/// System Stats: a live dashboard of CPU, GPU, memory, thermals, cooling,
/// power, network and storage, opened from its own button in the island's
/// header (or the Apps launcher).
///
/// Nothing is measured while the dashboard is closed: sampling starts when
/// it appears and stops when it goes away. Every number comes from a
/// public macOS interface; what macOS doesn't expose (CPU/GPU temperature,
/// fan speed and control) is labelled unavailable, never estimated.
@MainActor
final class SystemStatsFeature: IslandFeature {
    let id = FeatureID.systemStats
    let title = "System Stats"
    let symbolName = "gauge.with.dots.needle.67percent"
    let summary = "Live CPU, GPU, memory, thermal, battery, power, network and storage readings. Measures only while the dashboard is open."
    let showsHeaderButton = true
    let expandedContentWidth: CGFloat? = SystemStatsLayout.contentWidth

    let manager: SystemStatsManager

    init(settings: AppSettings) {
        manager = SystemStatsManager(settings: settings)
    }

    var expandedContentHeight: CGFloat {
        manager.showsDetails ? SystemStatsLayout.detailedHeight : SystemStatsLayout.overviewHeight
    }

    func activate(host: IslandHost) {}

    func deactivate() {
        manager.stopAll()
    }

    func makeExpandedView() -> AnyView {
        AnyView(SystemStatsDashboard(manager: manager))
    }
}

enum SystemStatsLayout {
    static let contentWidth: CGFloat = 640
    static let cardHeight: CGFloat = 92
    static let spacing: CGFloat = 8
    static let footerHeight: CGFloat = 22
    static let pickerHeight: CGFloat = 26
    static let detailHeight: CGFloat = 222

    static var overviewHeight: CGFloat {
        2 * cardHeight + spacing + spacing + footerHeight + 4
    }

    static var detailedHeight: CGFloat {
        overviewHeight + spacing + pickerHeight + spacing + detailHeight
    }
}
