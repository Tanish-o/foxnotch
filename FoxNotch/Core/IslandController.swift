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
    /// The Smart Activity Stack overview card list is showing over the
    /// expanded island.
    private(set) var isStackOverviewOpen = false
    private(set) var liveActivities: [FeatureID: LiveActivity] = [:]
    private(set) var currentAlert: IslandAlert?
    /// The activity the user picked (activity selector, stack card, or tab)
    /// while several were live. It wins over priority for the collapsed island
    /// until it ends; alerts (system events, highlights) still come first.
    private(set) var preferredActivity: FeatureID?
    /// Direction of the last view change: +1 next, -1 previous (swipe or
    /// arrow keys), 0 for any other change (tabs, opening). The incoming
    /// view slides in from that side.
    private(set) var navigationDirection = 0
    /// Live feedback while a horizontal swipe is in progress, -1...1 (the
    /// content leans that way); 0 when no swipe is going on.
    var swipeProgress: CGFloat = 0
    /// The island was opened from the keyboard (its shortcut), so it takes
    /// keyboard focus for the arrow keys and Escape. Cleared on collapse.
    private(set) var wantsKeyFocus = false
    /// The open island shows a one-line "swipe or ← →" hint above its page
    /// dots: for the first few openings with more than one view, until the
    /// user has changed view by swiping, the arrow keys or the dots.
    private(set) var showsNavigationHint = false
    @ObservationIgnored private var navigationHintTask: Task<Void, Never>?
    /// Openings that show the hint, at most.
    static let navigationHintLimit = 3
    /// Extra island height while the hint shows, so it sits below the view's
    /// content instead of covering it (it used to hide the Play button).
    static let navigationHintHeight: CGFloat = 32
    /// The feature that was showing before a header button (e.g. System
    /// Stats) opened its own; clicking that button again goes back to it.
    @ObservationIgnored private var featureBeforeHeaderButton: FeatureID?

    /// When each live activity appeared, so the most recent wins at equal
    /// priority.
    @ObservationIgnored private var liveActivityOrder: [FeatureID: Int] = [:]
    @ObservationIgnored private var liveActivityCounter = 0
    /// Last time each activity entered or changed state.
    @ObservationIgnored private var liveActivityUpdatedAt: [FeatureID: Date] = [:]
    /// Activities dismissed by the user (cleared when they end or change state).
    @ObservationIgnored private var dismissedActivities: Set<FeatureID> = []
    /// Tracks the last displayed live activity for anti-flicker cooldown.
    @ObservationIgnored private var lastDisplayedActivityID: FeatureID?
    @ObservationIgnored private var lastAutoSwitchDate: Date?
    /// Single event-driven expiration timer scheduled only for the earliest `expiresAt`.
    @ObservationIgnored private var expirationTask: Task<Void, Never>?
    @ObservationIgnored private var alertQueue: [IslandAlert] = []
    @ObservationIgnored private var collapseTask: Task<Void, Never>?
    @ObservationIgnored private var alertTask: Task<Void, Never>?
    /// The user's notification switches and duplicate suppression, applied
    /// to every alert.
    @ObservationIgnored private let notices = IslandNoticeFilter()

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
        if let preferred = preferredActivity,
           registry.isActive(preferred),
           !dismissedActivities.contains(preferred),
           let activity = liveActivities[preferred],
           isShownAroundNotch(activity),
           isCategoryEnabled(for: preferred, activity: activity) {
            return (id: preferred, activity: activity)
        }
        // Real activities always beat ambient ones (home screen wings).
        let candidates = liveActivities
            .filter { id, activity in
                registry.isActive(id)
                    && !dismissedActivities.contains(id)
                    && isShownAroundNotch(activity)
                    && isCategoryEnabled(for: id, activity: activity)
            }
            .map { id, activity -> (id: FeatureID, activity: LiveActivity, stacked: StackedActivity) in
                (id: id, activity: activity, stacked: makeStackedActivity(id: id, activity: activity))
            }

        guard let best = candidates.max(by: { lhs, rhs in
            let lAmbient = lhs.activity.isAmbient ? 0 : 1
            let rAmbient = rhs.activity.isAmbient ? 0 : 1
            if lAmbient != rAmbient { return lAmbient < rAmbient }
            if lhs.stacked.effectivePriority != rhs.stacked.effectivePriority {
                return lhs.stacked.effectivePriority < rhs.stacked.effectivePriority
            }
            return (liveActivityOrder[lhs.id] ?? 0) < (liveActivityOrder[rhs.id] ?? 0)
        }) else {
            return nil
        }

        // Respect auto-switch off and anti-flicker cooldown against the currently displayed activity.
        if let currentID = lastDisplayedActivityID,
           currentID != best.id,
           let current = candidates.first(where: { $0.id == currentID }),
           !current.activity.isAmbient,
           !best.activity.isAmbient {
            let allowSwitch = ActivityStackPolicy.canAutoSwitch(
                from: current.stacked,
                to: best.stacked,
                autoSwitchEnabled: settings.activityAutoSwitch,
                cooldown: settings.activityAntiFlickerSeconds,
                lastSwitchDate: lastAutoSwitchDate,
                now: Date()
            )
            if !allowSwitch {
                return (id: current.id, activity: current.activity)
            }
        }
        return (id: best.id, activity: best.activity)
    }

    /// Ordered Smart Activity Stack: all active, paused, completed, or alert
    /// non-ambient activities from enabled features whose category is enabled.
    var activityStack: [StackedActivity] {
        liveActivities
            .filter { id, activity in
                !activity.isAmbient
                    && !dismissedActivities.contains(id)
                    && registry.isActive(id)
                    && isCategoryEnabled(for: id, activity: activity)
            }
            .map { makeStackedActivity(id: $0.key, activity: $0.value) }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                if lhs.effectivePriority != rhs.effectivePriority {
                    return lhs.effectivePriority > rhs.effectivePriority
                }
                return (liveActivityOrder[lhs.id] ?? 0) > (liveActivityOrder[rhs.id] ?? 0)
            }
    }

    /// How many additional live activities are stacked behind the primary one.
    var stackOverflowCount: Int {
        max(0, activeActivities.count - 1)
    }

    /// Whether the user's "Around the notch" switches let an activity
    /// show in the collapsed island. A hidden one keeps running and stays
    /// in the activity selector of the open island.
    private func isShownAroundNotch(_ activity: LiveActivity) -> Bool {
        activity.indicator.map { settings.isIndicatorEnabled($0) } ?? true
    }

    private func isCategoryEnabled(for id: FeatureID, activity: LiveActivity) -> Bool {
        if activity.isAmbient { return true }
        let category = activity.category ?? ActivityCategory.inferred(for: id, indicator: activity.indicator)
        return settings.isActivityCategoryEnabled(category)
    }

    private func makeStackedActivity(id: FeatureID, activity: LiveActivity) -> StackedActivity {
        let feature = registry.feature(id)
        let category = activity.category ?? ActivityCategory.inferred(for: id, indicator: activity.indicator)
        let effective = ActivityStackPolicy.effectivePriority(
            basePriority: activity.priority,
            category: category,
            state: activity.state,
            categoryOverrides: settings.activityCategoryPriorities
        )
        return StackedActivity(
            id: id,
            category: category,
            state: activity.state,
            title: feature?.title ?? id.rawValue,
            subtitle: activity.subtitle,
            symbolName: feature?.symbolName ?? category.symbolName,
            basePriority: activity.priority,
            effectivePriority: effective,
            isAmbient: activity.isAmbient,
            isDismissible: activity.isDismissible,
            isPinned: preferredActivity == id,
            indicator: activity.indicator,
            updatedAt: liveActivityUpdatedAt[id] ?? Date(),
            expiresAt: activity.expiresAt
        )
    }

    var visibleFeatures: [any IslandFeature] { registry.enabled }

    /// Features with something going on now (a live activity), in Smart
    /// Activity Stack priority order: the choices of the activity selector.
    var activeActivities: [any IslandFeature] {
        activityStack.compactMap { registry.feature($0.id) }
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
            if isStackOverviewOpen {
                content = max(content, Self.stackOverviewHeight(count: activityStack.count))
            }
            if showsNavigationHint, !isLauncherOpen, !isStackOverviewOpen { content += Self.navigationHintHeight }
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

    /// The glow's mood (Smart Reactive Island; off: always neutral, the
    /// original glow).
    var mood: IslandMood {
        guard settings.reactiveIsland else { return .neutral }
        return IslandMood.resolve(mode: mode, alert: currentAlert, live: topLiveActivity?.activity)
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

    /// The island's shortcut: like `toggle`, and an island it opens takes
    /// keyboard focus, so the arrow keys and Escape work right away.
    func toggleFromKeyboard(feature: FeatureID? = nil) {
        toggle(feature: feature)
        if isOpen { wantsKeyFocus = true }
    }

    // MARK: - View navigation (swipe, arrow keys)

    /// The views swipes and the arrow keys move through: every feature
    /// that is switched on and running, in the island's order (the order
    /// of the Apps launcher), so positions never jump around.
    var navigableFeatures: [FeatureID] {
        visibleFeatures.map(\.id).filter { registry.isActive($0) }
    }

    /// Position of the view showing now among `navigableFeatures`.
    var navigationIndex: Int? {
        selectedFeature.flatMap { navigableFeatures.firstIndex(of: $0) }
    }

    /// Moves to the next (+1) or previous (-1) view while the island is
    /// open. Stops at the first and last view; with one view it does
    /// nothing; with nothing showing it goes to Home. Returns whether the
    /// view changed.
    @discardableResult
    func navigate(by step: Int) -> Bool {
        guard isOpen, step != 0 else { return false }
        let views = navigableFeatures
        guard let index = navigationIndex else {
            guard let target = homeFeature ?? views.first else { return false }
            withAnimation(navigationAnimation) { select(target) }
            return true
        }
        let next = index + (step > 0 ? 1 : -1)
        guard views.indices.contains(next) else { return false }
        withAnimation(navigationAnimation) {
            select(views[next], direction: step > 0 ? 1 : -1)
        }
        navigationLearned()
        return true
    }

    /// The user has changed view by swiping, the arrow keys or the page
    /// dots: the hint has done its job and never shows again.
    func navigationLearned() {
        if !settings.navigationHintLearned { settings.navigationHintLearned = true }
        hideNavigationHint()
    }

    private func showNavigationHintIfNeeded() {
        guard !settings.navigationHintLearned,
              settings.navigationHintsShown < Self.navigationHintLimit,
              navigableFeatures.count > 1 else { return }
        settings.navigationHintsShown += 1
        showsNavigationHint = true
        navigationHintTask?.cancel()
        navigationHintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, !Task.isCancelled else { return }
            withAnimation(self.prefersReducedMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.5)) {
                self.showsNavigationHint = false
            }
        }
    }

    private func hideNavigationHint() {
        navigationHintTask?.cancel()
        showsNavigationHint = false
    }

    /// Whether motion should be kept to a minimum (macOS Reduce Motion or
    /// FOXNOTCH's "Reduced motion" animation style).
    var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || settings.animationStyle == .reduced
    }

    private var navigationAnimation: Animation {
        prefersReducedMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.32)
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
        closeStackOverview()
        isLauncherOpen.toggle()
    }

    /// Opens the island on the Apps launcher (e.g. from FOXNOTCH's menu).
    func openLauncher() {
        if !isOpen { expand(on: nil) }
        closeStackOverview()
        isLauncherOpen = true
    }

    func closeLauncher() {
        if isLauncherOpen { isLauncherOpen = false }
    }

    // MARK: - Smart Activity Stack

    /// Height needed for the expanded Smart Activity Stack card list.
    static func stackOverviewHeight(count: Int) -> CGFloat {
        guard count > 0 else { return 120 }
        let rows = min(count, 4)
        return CGFloat(rows) * 52 + CGFloat(max(0, rows - 1)) * 8 + 44
    }

    func toggleStackOverview() {
        guard isOpen else { return }
        closeLauncher()
        isStackOverviewOpen.toggle()
    }

    func openStackOverview() {
        if !isOpen { expand(on: nil) }
        closeLauncher()
        isStackOverviewOpen = true
    }

    func closeStackOverview() {
        if isStackOverviewOpen { isStackOverviewOpen = false }
    }

    /// Cycles directly through active stacked activities (smart order).
    /// Returns whether the selected/displayed activity changed.
    @discardableResult
    func cycleActivity(by step: Int) -> Bool {
        let stack = activityStack
        guard stack.count >= 2, step != 0 else { return false }
        let currentID = selectedFeature ?? topLiveActivity?.id
        let index = currentID.flatMap { id in stack.firstIndex(where: { $0.id == id }) } ?? 0
        let count = stack.count
        let nextIndex = ((index + (step > 0 ? 1 : -1)) % count + count) % count
        let nextID = stack[nextIndex].id
        closeStackOverview()
        if isOpen {
            withAnimation(navigationAnimation) {
                select(nextID, direction: step > 0 ? 1 : -1)
            }
        } else {
            preferredActivity = nextID
            lastDisplayedActivityID = nextID
            lastAutoSwitchDate = Date()
        }
        return true
    }

    /// Dismisses a dismissible activity from the Smart Activity Stack without
    /// disabling the underlying feature. Re-appears automatically if the
    /// feature posts a new state or restarts its activity.
    func dismissActivity(_ feature: FeatureID) {
        guard let activity = liveActivities[feature], activity.isDismissible else { return }
        dismissedActivities.insert(feature)
        if preferredActivity == feature { preferredActivity = nil }
        if lastDisplayedActivityID == feature { lastDisplayedActivityID = nil }
        if isOpen, selectedFeature == feature, let next = mainScreenFeature(), next != feature {
            navigationDirection = 0
            selectedFeature = next
            registry.feature(next)?.didBecomeVisible()
        }
        if isStackOverviewOpen, activityStack.isEmpty {
            closeStackOverview()
        }
        updateDisplayedActivityTracking()
    }

    /// A feature's own header button: opens it, or, if it is already
    /// showing, goes back to what was showing before (or closes the island
    /// if there was nothing).
    func toggleHeaderFeature(_ feature: FeatureID) {
        guard isOpen else { return }
        if selectedFeature == feature {
            closeLauncher()
            closeStackOverview()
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

    func select(_ feature: FeatureID, direction: Int = 0) {
        closeLauncher()
        closeStackOverview()
        guard registry.isActive(feature) else { return }
        navigationDirection = direction
        // Picking a live activity makes it the one shown when collapsed.
        // (Ambient wings never outrank a real activity.)
        if let activity = liveActivities[feature], !activity.isAmbient {
            preferredActivity = feature
            lastDisplayedActivityID = feature
            lastAutoSwitchDate = Date()
        }
        selectedFeature = feature
        registry.feature(feature)?.didBecomeVisible()
    }

    func collapse() {
        collapseTask?.cancel()
        isOpen = false
        wantsKeyFocus = false
        swipeProgress = 0
        hideNavigationHint()
        closeLauncher()
        closeStackOverview()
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
        navigationDirection = 0
        closeLauncher()
        closeStackOverview()
        let wasOpen = isOpen
        isOpen = true
        if let target { registry.feature(target)?.didBecomeVisible() }
        if !wasOpen { showNavigationHintIfNeeded() }
    }

    /// The view the island opens on: the feature of the alert being
    /// clicked, else the user's Default Home View (Settings ›
    /// Personalisation), falling back to Home when that feature is
    /// switched off or not running.
    func defaultFeature() -> FeatureID? {
        let active = visibleFeatures.map(\.id).filter { registry.isActive($0) }
        if let feature = currentAlert?.featureID, active.contains(feature) { return feature }
        if let chosen = chosenStartFeature(active: active) { return chosen }
        if let live = topLiveActivity, !live.activity.isAmbient { return live.id }
        // Nothing going on: the home screen is the idle state.
        if let home = homeFeature { return home }
        if let live = topLiveActivity?.id { return live }
        if let selected = selectedFeature, active.contains(selected) { return selected }
        return active.first
    }

    /// The feature chosen as Default Home View, if it can show now; Home
    /// if the chosen one can't; nil for "Active Activity".
    private func chosenStartFeature(active: [FeatureID]) -> FeatureID? {
        guard case .feature(let chosen) = settings.startView else { return nil }
        if active.contains(chosen) { return chosen }
        return homeFeature
    }

    /// Where the open island goes when the activity it shows ends: the
    /// Default Home View (staying put if that is the one showing), else the
    /// next activity, else Home.
    private func mainScreenFeature() -> FeatureID? {
        let active = visibleFeatures.map(\.id).filter { registry.isActive($0) }
        if let chosen = chosenStartFeature(active: active) { return chosen }
        if let live = topLiveActivity?.id { return live }
        return homeFeature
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
        let now = Date()
        let previous = liveActivities[feature]
        let endedWasAmbient = previous?.isAmbient ?? true

        if var activity {
            // Auto-assign expiration for completed activities when the feature didn't supply one.
            if activity.state == .completed, activity.expiresAt == nil {
                activity.expiresAt = now.addingTimeInterval(max(1, settings.activityCompletedTTL))
            }
            let stateChanged = previous?.state != activity.state || previous?.subtitle != activity.subtitle
            if previous == nil {
                liveActivityCounter += 1
                liveActivityOrder[feature] = liveActivityCounter
                dismissedActivities.remove(feature)
            } else if stateChanged {
                // Re-surface a dismissed activity if its state genuinely changed.
                dismissedActivities.remove(feature)
            }
            liveActivityUpdatedAt[feature] = now
            liveActivities[feature] = activity
            scheduleExpirationTask()
            updateDisplayedActivityTracking(now: now)
            return
        }

        // Activity ended.
        liveActivityOrder[feature] = nil
        liveActivityUpdatedAt[feature] = nil
        dismissedActivities.remove(feature)
        liveActivities[feature] = nil
        if lastDisplayedActivityID == feature { lastDisplayedActivityID = nil }
        // The chosen activity ended: fall back to priority, and if it was
        // on screen in the open island, move to the next active one.
        if preferredActivity == feature { preferredActivity = nil }
        if isStackOverviewOpen, activityStack.isEmpty {
            closeStackOverview()
        }
        // The last activity ending brings back the home screen.
        // (Home's own items changing is not an activity ending.)
        if isOpen, selectedFeature == feature, !endedWasAmbient, let next = mainScreenFeature(), next != feature {
            navigationDirection = 0
            selectedFeature = next
            registry.feature(next)?.didBecomeVisible()
        }
        scheduleExpirationTask()
        updateDisplayedActivityTracking(now: now)
    }

    private func updateDisplayedActivityTracking(now: Date = Date()) {
        guard let shownID = topLiveActivity?.id else {
            lastDisplayedActivityID = nil
            return
        }
        if lastDisplayedActivityID != shownID {
            lastDisplayedActivityID = shownID
            lastAutoSwitchDate = now
        }
    }

    /// Schedules a single lightweight task for the earliest expiring activity
    /// (zero polling when no activities have an expiration date).
    private func scheduleExpirationTask() {
        expirationTask?.cancel()
        let now = Date()
        let soonest = liveActivities
            .compactMap { id, activity -> (FeatureID, Date)? in
                guard let expiry = activity.expiresAt else { return nil }
                return (id, expiry)
            }
            .min { $0.1 < $1.1 }

        guard let (id, expiry) = soonest else { return }
        let wait = max(0.05, expiry.timeIntervalSince(now))
        expirationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.expireDueActivities(now: Date())
        }
    }

    private func expireDueActivities(now: Date) {
        let expired = liveActivities.compactMap { id, activity -> FeatureID? in
            guard let expiry = activity.expiresAt, expiry <= now else { return nil }
            return id
        }
        for id in expired {
            setLiveActivity(nil, for: id)
        }
        if expired.isEmpty {
            scheduleExpirationTask()
        }
    }

    func enqueueAlert(_ alert: IslandAlert) {
        // Settings › Notifications: switched-off kinds, "Only critical
        // alerts", duplicates and unchanged states never reach the queue.
        guard notices.admit(alert, settings: settings) else { return }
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
        expirationTask?.cancel()
        alertQueue.removeAll()
        currentAlert = nil
        liveActivities.removeAll()
        liveActivityOrder.removeAll()
        liveActivityUpdatedAt.removeAll()
        dismissedActivities.removeAll()
        lastDisplayedActivityID = nil
        lastAutoSwitchDate = nil
        preferredActivity = nil
        isStackOverviewOpen = false
        isOpen = false
        isHovering = false
    }

    #if DEBUG
    /// Self-tests only: the open island showing nothing.
    func debugClearSelection() {
        selectedFeature = nil
    }
    #endif

    /// Picks another tab if the selected feature was switched off.
    func featuresChanged() {
        if let selected = selectedFeature, !registry.isActive(selected) {
            navigationDirection = 0
            selectedFeature = visibleFeatures.first { registry.isActive($0.id) }?.id
        }
    }
}
