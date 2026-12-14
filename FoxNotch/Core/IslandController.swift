import AppKit
import SwiftUI

/// What the island is showing right now. Exactly one at a time, in priority
/// order: expanded (the user is interacting) > alert > live activity > idle.
enum IslandMode: Equatable {
    case idle
    case live(FeatureID)
    case alert(UUID)
    case expanded(FeatureID?)

    var isCollapsedLive: Bool {
        if case .live = self { return true }
        return false
    }

    var isExpanded: Bool {
        if case .expanded = self { return true }
        return false
    }
}

/// The island's shape for the current mode. Animating between two layouts
/// gives the island its morphing motion.
struct IslandLayout: Equatable {
    var size: CGSize
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// 0...1, multiplied by the user's glow intensity.
    var glowStrength: Double
    /// 0...1, how far the soft ambient light spreads below the island. Kept
    /// low at idle so the glow hugs the notch instead of hanging under it.
    var glowSpread: Double
}

/// The island's state machine and the single `IslandHost` that features use.
///
/// It owns hover/collapse timing, the alert queue and live-activity
/// arbitration. It has no knowledge of any specific feature.
@MainActor
@Observable
final class IslandController: IslandHost {
    /// Fixed size of the transparent panel that hosts the island. It is large
    /// enough for the biggest island plus its glow; areas outside the island
    /// let clicks pass through to the menu bar and apps below.
    /// Tall enough for the System Stats dashboard with its details open.
    static let canvasSize = CGSize(width: 820, height: 680)

    let registry: FeatureRegistry
    let settings: AppSettings

    var geometry: NotchGeometry = .placeholder

    private(set) var isHovering = false
    private(set) var isOpen = false
    private(set) var selectedFeature: FeatureID?
    /// The Apps launcher (grid of all features) is showing over the
    /// expanded island. Closed whenever a feature is picked or the island
    /// opens or collapses.
    private(set) var isLauncherOpen = false
    private(set) var liveActivities: [FeatureID: LiveActivity] = [:]
    private(set) var currentAlert: IslandAlert?
    /// The activity the user picked (activity selector or tab) while
    /// several were live. It wins over priority for the collapsed island
    /// until it ends; alerts (system events, highlights) still come first.
    private(set) var preferredActivity: FeatureID?
    /// The feature that was showing before a header button (e.g. System
    /// Stats) opened its own; clicking that button again goes back to it.
    @ObservationIgnored private var featureBeforeHeaderButton: FeatureID?

    /// When each live activity appeared, so the most recent wins at equal
    /// priority.
    @ObservationIgnored private var liveActivityOrder: [FeatureID: Int] = [:]
    @ObservationIgnored private var liveActivityCounter = 0
    @ObservationIgnored private var alertQueue: [IslandAlert] = []
    @ObservationIgnored private var collapseTask: Task<Void, Never>?
    @ObservationIgnored private var alertTask: Task<Void, Never>?

    private static let maxQueuedAlerts = 5

    init(registry: FeatureRegistry, settings: AppSettings) {
        self.registry = registry
        self.settings = settings
    }

    // MARK: - Derived state

    var mode: IslandMode {
        if isOpen { return .expanded(selectedFeature) }
        if let alert = currentAlert { return .alert(alert.id) }
        if let live = topLiveActivity { return .live(live.id) }
        return .idle
    }

    var topLiveActivity: (id: FeatureID, activity: LiveActivity)? {
        if let preferred = preferredActivity, registry.isActive(preferred), let activity = liveActivities[preferred] {
            return (id: preferred, activity: activity)
        }
        // Real activities always beat ambient ones (home screen wings).
        return liveActivities
            .filter { registry.isActive($0.key) }
            .max {
                ($0.value.isAmbient ? 0 : 1, $0.value.priority, liveActivityOrder[$0.key] ?? 0)
                    < ($1.value.isAmbient ? 0 : 1, $1.value.priority, liveActivityOrder[$1.key] ?? 0)
            }
            .map { (id: $0.key, activity: $0.value) }
    }

    var visibleFeatures: [any IslandFeature] { registry.enabled }

    /// Features with something going on now (a live activity), in tab
    /// order: the choices of the activity selector.
    var activeActivities: [any IslandFeature] {
        visibleFeatures.filter {
            guard let activity = liveActivities[$0.id] else { return false }
            return !activity.isAmbient && registry.isActive($0.id)
        }
    }

    /// The enabled, running home screen feature, if any.
    var homeFeature: FeatureID? {
        visibleFeatures.first { $0.isHome && registry.isActive($0.id) }?.id
    }

    var selectedFeatureModule: (any IslandFeature)? {
        selectedFeature.flatMap { registry.feature($0) }
    }

    var layout: IslandLayout {
        let notch = geometry.notchSize
        let scale = settings.islandSize.scale

        switch mode {
        case .idle:
            return IslandLayout(
                size: CGSize(width: notch.width + 2 * 6, height: notch.height),
                topRadius: 6, bottomRadius: geometry.hasNotch ? 10 : notch.height / 2,
                glowStrength: 0.6, glowSpread: 0.35
            )
        case .live:
            let activity = topLiveActivity?.activity
            // Both wings get the width of the wider one, so the gap in the
            // middle stays exactly over the physical notch.
            let wings = 2 * (activity?.wingWidth ?? 0)
            return IslandLayout(
                size: CGSize(width: notch.width + wings + 2 * 8, height: notch.height),
                topRadius: 8, bottomRadius: geometry.hasNotch ? 13 : notch.height / 2,
                glowStrength: 0.85, glowSpread: 0.6
            )
        case .alert:
            let content = currentAlert?.contentHeight ?? 60
            return IslandLayout(
                size: CGSize(width: max(notch.width + 240, 420 * scale), height: notch.height + content + 12),
                topRadius: 10, bottomRadius: 24,
                glowStrength: 0.9, glowSpread: 0.85
            )
        case .expanded:
            var content = selectedFeatureModule?.expandedContentHeight ?? 120
            // The launcher never gets clipped: the island grows if a short
            // feature can't hold its grid.
            if isLauncherOpen {
                content = max(content, Self.launcherHeight(featureCount: visibleFeatures.count))
            }
            var width = max(notch.width + 2 * 190, 590 * scale)
            if let wanted = selectedFeatureModule?.expandedContentWidth {
                // Room for the content plus its side padding, within the
                // canvas (leaving space for the glow).
                width = min(max(width, wanted + 40), Self.canvasSize.width - 80)
            }
            return IslandLayout(
                size: CGSize(width: width, height: notch.height + content + 16),
                topRadius: 12, bottomRadius: 28,
                glowStrength: selectedFeatureModule?.expandedGlow ?? 1.0, glowSpread: 1.0
            )
        }
    }

    /// The island's frame in global screen coordinates, for hit testing.
    var islandFrame: CGRect {
        let size = layout.size
        var rect = CGRect(
            x: geometry.notchMidX - size.width / 2,
            y: geometry.islandTop - size.height,
            width: size.width,
            height: size.height
        )
        if mode == .idle {
            // A slightly larger target makes the idle notch easier to hit.
            rect = rect.insetBy(dx: -8, dy: 0)
            rect.origin.y -= 4
            rect.size.height += 4
        }
        if isOpen {
            // Hysteresis so the island doesn't collapse at the exact border.
            rect = rect.insetBy(dx: -6, dy: -6)
        }
        // Include the strip above the island so the pointer at the very top
        // edge of a floating island still counts as inside.
        rect.size.height = max(rect.height, geometry.screenFrame.maxY - rect.minY)
        return rect
    }

    var animation: Animation {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            return .easeInOut(duration: 0.18)
        }
        // Opening is a lively spring; closing settles a little faster and
        // without overshoot, so the island tucks back into the notch.
        switch settings.animationStyle {
        case .fluid: return isOpen ? .spring(response: 0.34, dampingFraction: 0.78) : .spring(response: 0.28, dampingFraction: 0.92)
        case .subtle: return isOpen ? .smooth(duration: 0.28) : .smooth(duration: 0.22)
        case .reduced: return .easeInOut(duration: 0.18)
        }
    }

    // MARK: - Pointer

    /// Called by the window controller whenever the pointer moves.
    func pointerChanged(inside: Bool) {
        guard inside != isHovering else { return }
        isHovering = inside

        if inside {
            collapseTask?.cancel()
            if settings.expandOnHover, !isOpen {
                expand(on: nil)
            }
        } else if isOpen {
            scheduleCollapse()
        }
    }

    /// A click on the island while it is collapsed opens it.
    func handleTap() {
        guard !isOpen else { return }
        expand(on: nil)
    }

    /// A click anywhere outside the island closes it.
    func handleClickOutside() {
        guard isOpen, !isHovering else { return }
        collapse()
    }

    // MARK: - Opening and closing

    /// Toggles the island, e.g. from a keyboard shortcut. With a feature,
    /// opens on that feature (or closes if it is already showing).
    func toggle(feature: FeatureID? = nil) {
        if isOpen, feature == nil || feature == selectedFeature {
            collapse()
        } else {
            expand(on: feature)
        }
    }

    // MARK: - Apps launcher

    /// Features per row in the launcher grid.
    static let launcherColumns = 5

    /// Height of the launcher panel for a number of features.
    static func launcherHeight(featureCount: Int) -> CGFloat {
        let rows = max(1, Int((Double(featureCount) / Double(launcherColumns)).rounded(.up)))
        return CGFloat(rows) * 64 + CGFloat(rows - 1) * 8 + 24
    }

    func toggleLauncher() {
        guard isOpen else { return }
        isLauncherOpen.toggle()
    }

    /// Opens the island on the Apps launcher (e.g. from FOXNOTCH's menu).
    func openLauncher() {
        if !isOpen { expand(on: nil) }
        isLauncherOpen = true
    }

    func closeLauncher() {
        if isLauncherOpen { isLauncherOpen = false }
    }

    /// A feature's own header button: opens it, or, if it is already
    /// showing, goes back to what was showing before (or closes the island
    /// if there was nothing).
    func toggleHeaderFeature(_ feature: FeatureID) {
        guard isOpen else { return }
        if selectedFeature == feature {
            closeLauncher()
            if let previous = featureBeforeHeaderButton, previous != feature, registry.isActive(previous) {
                featureBeforeHeaderButton = nil
                select(previous)
            } else {
                featureBeforeHeaderButton = nil
                collapse()
            }
        } else {
            featureBeforeHeaderButton = selectedFeature
            select(feature)
        }
    }

    func select(_ feature: FeatureID) {
        closeLauncher()
        guard registry.isActive(feature) else { return }
        // Picking a live activity makes it the one shown when collapsed.
        // (Ambient wings never outrank a real activity.)
        if let activity = liveActivities[feature], !activity.isAmbient { preferredActivity = feature }
        selectedFeature = feature
        registry.feature(feature)?.didBecomeVisible()
    }

    func collapse() {
        collapseTask?.cancel()
        isOpen = false
        closeLauncher()
        // Alerts that arrived while the island was open: show them once the
        // island has settled back.
        if currentAlert == nil, !alertQueue.isEmpty {
            alertTask?.cancel()
            alertTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(0.35))
                guard let self, !Task.isCancelled, !self.isOpen, self.currentAlert == nil else { return }
                self.showNextAlert()
            }
        }
    }

    private func expand(on feature: FeatureID?) {
        collapseTask?.cancel()
        let target = feature ?? defaultFeature()

        // Opening the island dismisses the alert that is showing (the user
        // has seen it). Queued alerts wait and appear after the island
        // closes again.
        if currentAlert != nil {
            alertTask?.cancel()
            currentAlert = nil
        }
        alertQueue.removeAll { $0.isTransient }

        selectedFeature = target
        closeLauncher()
        isOpen = true
        if let target { registry.feature(target)?.didBecomeVisible() }
    }

    private func defaultFeature() -> FeatureID? {
        let active = visibleFeatures.map(\.id).filter { registry.isActive($0) }
        if let feature = currentAlert?.featureID, active.contains(feature) { return feature }
        if let live = topLiveActivity, !live.activity.isAmbient { return live.id }
        // Nothing going on: the home screen is the idle state.
        if let home = homeFeature { return home }
        if let live = topLiveActivity?.id { return live }
        if let selected = selectedFeature, active.contains(selected) { return selected }
        return active.first
    }

    private func scheduleCollapse() {
        collapseTask?.cancel()
        let delay = max(0, settings.collapseDelay)
        collapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, !self.isHovering else { return }
            self.collapse()
        }
    }

    // MARK: - IslandHost

    func setLiveActivity(_ activity: LiveActivity?, for feature: FeatureID) {
        if activity == nil {
            liveActivityOrder[feature] = nil
        } else if liveActivities[feature] == nil {
            liveActivityCounter += 1
            liveActivityOrder[feature] = liveActivityCounter
        }
        liveActivities[feature] = activity
        guard activity == nil else { return }
        // The chosen activity ended: fall back to priority, and if it was
        // on screen in the open island, move to the next active one.
        if preferredActivity == feature { preferredActivity = nil }
        // The last activity ending brings back the home screen.
        if isOpen, selectedFeature == feature, let next = topLiveActivity?.id ?? homeFeature, next != feature {
            selectedFeature = next
            registry.feature(next)?.didBecomeVisible()
        }
    }

    func enqueueAlert(_ alert: IslandAlert) {
        // Same alert as the one showing: update it in place and restart its
        // timer. Keeping the id means no transition, just the new values.
        if let current = currentAlert, let key = alert.key, current.key == key {
            var updated = alert
            updated.id = current.id
            currentAlert = updated
            scheduleAlertEnd(after: updated.duration)
            return
        }
        // A late follow-up for an alert that is no longer showing: drop it.
        if alert.updatesOnly { return }

        // Momentary information (volume, brightness) is shown now or never:
        // queued, it would appear later with stale values.
        if alert.isTransient {
            guard !isOpen else { return }
            if let current = currentAlert, !Self.replaces(alert, current) { return }
            if let current = currentAlert, !current.isTransient { insertByPriority(current) }
            present(alert)
            return
        }

        if let key = alert.key, let index = alertQueue.firstIndex(where: { $0.key == key }) {
            alertQueue[index] = alert
        } else {
            insertByPriority(alert)
        }
        if alertQueue.count > Self.maxQueuedAlerts {
            alertQueue.removeLast(alertQueue.count - Self.maxQueuedAlerts)
        }
        guard !isOpen else { return }

        if let current = currentAlert {
            guard Self.replaces(alert, current) else { return }
            // The interrupted alert comes back afterwards unless it was
            // momentary.
            if !current.isTransient { insertByPriority(current) }
        }
        showNextAlert()
    }

    /// Whether `new` takes the place of the alert showing now: something
    /// more important always does; at equal priority the most recent
    /// momentary information wins (brightness, then volume → volume).
    private static func replaces(_ new: IslandAlert, _ current: IslandAlert) -> Bool {
        new.priority > current.priority || (new.priority == current.priority && current.isTransient)
    }

    /// Shows an alert right away, replacing the current one.
    private func present(_ alert: IslandAlert) {
        currentAlert = alert
        scheduleAlertEnd(after: alert.duration)
    }

    /// Queue order: priority, then arrival.
    private func insertByPriority(_ alert: IslandAlert) {
        let index = alertQueue.firstIndex { $0.priority < alert.priority } ?? alertQueue.endIndex
        alertQueue.insert(alert, at: index)
    }

    private func scheduleAlertEnd(after duration: TimeInterval) {
        alertTask?.cancel()
        alertTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled else { return }
            self.showNextAlert()
        }
    }

    func open(feature: FeatureID) {
        expand(on: feature)
    }

    private func showNextAlert() {
        alertTask?.cancel()
        guard !alertQueue.isEmpty else {
            currentAlert = nil
            return
        }
        let alert = alertQueue.removeFirst()
        currentAlert = alert
        scheduleAlertEnd(after: alert.duration)
    }

    /// Clears transient state when FOXNOTCH is switched off.
    func reset() {
        collapseTask?.cancel()
        alertTask?.cancel()
        alertQueue.removeAll()
        currentAlert = nil
        liveActivities.removeAll()
        liveActivityOrder.removeAll()
        preferredActivity = nil
        isOpen = false
        isHovering = false
    }

    /// Picks another tab if the selected feature was switched off.
    func featuresChanged() {
        if let selected = selectedFeature, !registry.isActive(selected) {
            selectedFeature = visibleFeatures.first { registry.isActive($0.id) }?.id
        }
    }
}
