import Foundation
import Observation

/// Owns every feature module and starts or stops each one according to
/// FOXNOTCH's on/off switch and the per-feature switches in Settings.
@MainActor
@Observable
final class FeatureRegistry {
    private(set) var all: [any IslandFeature] = []
    @ObservationIgnored private var active: Set<FeatureID> = []
    @ObservationIgnored private weak var host: IslandHost?
    @ObservationIgnored private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func register(_ feature: any IslandFeature) {
        precondition(!all.contains { $0.id == feature.id }, "Duplicate feature id \(feature.id.rawValue)")
        all.append(feature)
    }

    func feature(_ id: FeatureID) -> (any IslandFeature)? {
        all.first { $0.id == id }
    }

    /// Features the user has switched on, in the user's order (Settings ›
    /// Personalisation; registration order by default).
    var enabled: [any IslandFeature] {
        ordered.filter { settings.isFeatureEnabled($0.id) }
    }

    /// Every feature in the user's order.
    var ordered: [any IslandFeature] {
        settings.ordered(all.map(\.id.rawValue)).compactMap { id in all.first { $0.id.rawValue == id } }
    }

    /// Saves a new order of the enabled features (from dragging in Apps or
    /// Settings).
    func setOrder(ofEnabled ids: [FeatureID]) {
        settings.setFeatureOrder(visible: ids.map(\.rawValue), all: all.map(\.id.rawValue))
    }

    func isActive(_ id: FeatureID) -> Bool { active.contains(id) }

    /// Activates enabled features and deactivates the rest.
    func sync(host: IslandHost, appEnabled: Bool) {
        self.host = host
        for feature in all {
            let shouldRun = appEnabled && settings.isFeatureEnabled(feature.id)
            if shouldRun, !active.contains(feature.id) {
                Log.app.info("Activating feature \(feature.id.rawValue, privacy: .public)")
                active.insert(feature.id)
                feature.activate(host: host)
            } else if !shouldRun, active.contains(feature.id) {
                Log.app.info("Deactivating feature \(feature.id.rawValue, privacy: .public)")
                active.remove(feature.id)
                feature.deactivate()
                host.setLiveActivity(nil, for: feature.id)
            }
        }
    }

    #if DEBUG
    /// Debug snapshots only: marks features active without starting them.
    func debugMarkActive(host: IslandHost) {
        self.host = host
        active = Set(all.map(\.id))
    }
    #endif

    func deactivateAll() {
        for feature in all where active.contains(feature.id) {
            feature.deactivate()
            host?.setLiveActivity(nil, for: feature.id)
        }
        active.removeAll()
    }
}
