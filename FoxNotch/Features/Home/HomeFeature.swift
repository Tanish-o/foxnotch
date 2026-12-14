import SwiftUI

extension FeatureID {
    static let home = FeatureID("home")
}

/// Home: the customisable idle home screen. It is what the island opens on
/// when nothing is going on, and the island returns to it when the last
/// activity ends. Real activities (music, events, alerts, agents) keep
/// working exactly as before and always take precedence.
///
/// The layout, widgets and look are edited in the Home Screen editor
/// window and stored locally (`LayoutPersistenceManager`).
@MainActor
final class HomeFeature: IslandFeature {
    let id = FeatureID.home
    let title = "Home"
    let symbolName = "house.fill"
    let summary = "Your home screen: clocks, calendar, battery, system and more, arranged your way. Shown when nothing else is going on."
    let isHome = true

    let layouts = HomeLayoutManager()
    let data: HomeDataHub
    private lazy var editor = HomeEditorWindowController(feature: self)
    private weak var host: IslandHost?
    private var isActive = false
    private var observing = false

    init(sources: HomeSources) {
        data = HomeDataHub(sources: sources)
    }

    var expandedContentWidth: CGFloat? { IdleHomeLayout.contentWidth(for: layouts.live) }
    var expandedContentHeight: CGFloat { IdleHomeLayout.contentHeight(for: layouts.live) }
    var expandedGlow: Double? { layouts.live.theme.glowIntensity }

    func activate(host: IslandHost) {
        self.host = host
        isActive = true
        AppCommands.openHomeEditor = { [weak self] in self?.openEditor() }
        updateWings()
        guard !observing else { return }
        observing = true
        observeChanges({ [weak self] in
            self.map { [$0.layouts.live.collapsedLeading, $0.layouts.live.collapsedTrailing] } ?? []
        }) { [weak self] _ in
            self?.updateWings()
        }
    }

    func deactivate() {
        isActive = false
        host?.setLiveActivity(nil, for: id)
        AppCommands.openHomeEditor = nil
        editor.close()
        data.stopAll()
    }

    func makeExpandedView() -> AnyView {
        AnyView(IdleHomeView(feature: self))
    }

    func openEditor() {
        editor.show()
    }

    /// Shows the chosen items either side of the notch while the island is
    /// collapsed; an ambient activity that any real one replaces.
    private func updateWings() {
        guard isActive else { return }
        let layout = layouts.live
        let leading = layout.collapsedLeading, trailing = layout.collapsedTrailing
        guard leading != .none || trailing != .none else {
            host?.setLiveActivity(nil, for: id)
            return
        }
        let accent = layout.theme.accent.color
        host?.setLiveActivity(LiveActivity(
            priority: -100,
            leadingWidth: CompactItemView.width(for: leading),
            trailingWidth: CompactItemView.width(for: trailing),
            leading: AnyView(CompactItemView(item: leading, data: data, accent: accent, side: .leading)),
            trailing: AnyView(CompactItemView(item: trailing, data: data, accent: accent, side: .trailing)),
            isAmbient: true
        ), for: id)
    }
}
