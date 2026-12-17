#if DEBUG
import AppKit
import SwiftUI

/// Swipes and arrow keys through the real views in the real panel (unseen),
/// with trackpad-style scroll events and SwiftUI's real scroll views.
/// Run: FoxNotch.app/Contents/MacOS/FoxNotch --test-swipe
/// Uses scratch settings; features are shown but not started.
@MainActor
enum SwipeSelfTest {
    private static var failures = 0
    private static var passes = 0

    private static func check(_ condition: Bool, _ name: String) {
        if condition {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(name)")
        }
    }

    private struct Rig {
        let controller: IslandController
        let window: IslandWindowController
        let ai: AIUsageFeature
        let settings: AppSettings
    }

    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let scratch = FileManager.default.temporaryDirectory.appending(path: "foxnotch-swipe-test-\(UUID().uuidString)")
        LayoutPersistenceManager.debugFolder = scratch
        let suite = "foxnotch-swipe-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!

        let rig = makeRig(AppSettings(defaults: defaults))
        rig.window.debugShowUnseen()
        // 4 and 6 agents overflow the row; 2 fit, so nothing scrolls.
        for count in [4, 6, 2] {
            rig.ai.agents.debugInject(cards(count))
            everyTransition(rig, agents: count)
        }
        rig.ai.agents.debugInject(cards(4))
        agentsScrollFirst(rig)
        oddGestures(rig)
        rapidSwipes(rig)
        keyboard(rig)

        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: scratch)
        print("Swipe self-test: \(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    private static func makeRig(_ settings: AppSettings) -> Rig {
        settings.setFeature(.liveSports, enabled: true)
        settings.setFeature(.transfers, enabled: true)
        let activities = ActivityManager()
        let registry = FeatureRegistry(settings: settings)
        let ai = AIUsageFeature(settings: settings, activities: activities)
        registry.register(HomeFeature(sources: HomeSources()))
        registry.register(MusicFeature())
        registry.register(CalendarFeature(settings: settings))
        registry.register(LiveSportsFeature(settings: settings, activities: activities))
        registry.register(FileTransferFeature(settings: settings, activities: activities))
        registry.register(ai)
        registry.register(SystemStatsFeature(settings: settings))
        let controller = IslandController(registry: registry, settings: settings)
        registry.debugMarkActive(host: controller)
        activities.attach(host: controller)
        return Rig(controller: controller, window: IslandWindowController(controller: controller, settings: settings),
                   ai: ai, settings: settings)
    }

    private static func cards(_ count: Int) -> [AIProviderCard] {
        (1...count).map {
            AIProviderCard(id: "test-\($0)", name: "Agent \($0)", symbolName: "sparkles", components: [],
                           usage: .notSupported("Test agent"))
        }
    }

    // MARK: - Events

    private static func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.004), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    /// The middle of the open view, in window coordinates.
    private static func middle(_ rig: Rig) -> NSPoint {
        let frame = rig.controller.islandFrame
        return rig.window.debugPanel.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.minY + frame.height * 0.45))
    }

    private enum Phase: Int64 { case began = 1, changed = 2, ended = 4, cancelled = 8 }

    private static func scroll(_ rig: Rig, dx: Int32, dy: Int32 = 0, _ phase: Phase?, momentum: Int64 = 0) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase?.rawValue ?? 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        // The window an event belongs to (NSEvent.window).
        for field in [UInt32(51), 91, 92] {
            event.setIntegerValueField(CGEventField(rawValue: field)!, value: Int64(rig.window.debugPanel.windowNumber))
        }
        guard let event = NSEvent(cgEvent: event) else { return }
        rig.window.debugScroll(event, at: middle(rig))
    }

    /// One two-finger swipe with momentum. Negative: content moves left (next).
    private static func swipe(_ rig: Rig, _ direction: Int32, settle: TimeInterval = 0.45) {
        scroll(rig, dx: 4 * direction, .began)
        for _ in 0..<12 {
            scroll(rig, dx: 12 * direction, .changed)
            spin(0.008)
        }
        scroll(rig, dx: 0, .ended)
        scroll(rig, dx: 8 * direction, nil, momentum: 1)
        scroll(rig, dx: 4 * direction, nil, momentum: 2)
        scroll(rig, dx: 0, nil, momentum: 3)
        spin(settle)
    }

    private static func show(_ rig: Rig, _ feature: FeatureID) {
        rig.controller.open(feature: feature)
        spin(0.4)
    }

    private static func offset(_ rig: Rig) -> CGFloat? {
        rig.window.debugScroller(at: middle(rig))?.contentView.bounds.minX
    }

    /// Swipes until the view changes (a row of cards scrolls to its end
    /// first). Returns how many swipes it took, nil if it never changed.
    private static func swipeAway(_ rig: Rig, _ direction: Int32) -> Int? {
        let start = rig.controller.selectedFeature
        for count in 1...6 {
            swipe(rig, direction)
            if rig.controller.selectedFeature != start { return count }
        }
        return nil
    }

    // MARK: - Checks

    private static func everyTransition(_ rig: Rig, agents: Int) {
        let views = rig.controller.navigableFeatures
        check(views.count == 7 && views.contains(.aiUsage), "all seven views take part")
        for (direction, step) in [(Int32(-1), 1), (1, -1)] {
            let order = step > 0 ? views : views.reversed()
            show(rig, order[0])
            for (from, to) in zip(order, order.dropFirst()) {
                let count = swipeAway(rig, direction)
                check(rig.controller.selectedFeature == to,
                      "\(agents) agents: swipe \(step > 0 ? "left" : "right") goes \(from.rawValue) → \(to.rawValue), got \(rig.controller.selectedFeature?.rawValue ?? "none")")
                if from != .aiUsage || agents <= 3 {
                    check(count == 1, "\(agents) agents: \(from.rawValue) → \(to.rawValue) takes one swipe")
                }
                check(rig.controller.swipeProgress == 0 && rig.controller.isOpen, "nothing left leaning after \(from.rawValue) → \(to.rawValue)")
                // Carry on from the right place even if this step failed.
                if rig.controller.selectedFeature != to { show(rig, to) }
            }
            swipe(rig, direction)
            check(rig.controller.selectedFeature == order.last, "stops at \(order.last!.rawValue)")
        }
    }

    /// With more agents than fit, a swipe scrolls the cards while there are
    /// more that way, then leaves the view.
    private static func agentsScrollFirst(_ rig: Rig) {
        let views = rig.controller.navigableFeatures
        let index = views.firstIndex(of: .aiUsage)!
        show(rig, views[index - 1])
        show(rig, .aiUsage)
        check(offset(rig) == 0, "the cards start at the first agent")
        swipe(rig, -1)
        check(rig.controller.selectedFeature == .aiUsage && (offset(rig) ?? 0) > 50, "the first swipe left scrolls to more agents")
        swipe(rig, 1)
        swipe(rig, 1)
        check(rig.controller.selectedFeature == views[index - 1], "back at the first agent, a swipe right leaves for the previous view")

        show(rig, .aiUsage)
        swipe(rig, 1)
        check(rig.controller.selectedFeature == views[index - 1], "from the first agent, one swipe right goes to the previous view")
    }

    private static func oddGestures(_ rig: Rig) {
        show(rig, .aiUsage)
        scroll(rig, dx: 3, .began)
        for _ in 0..<4 { scroll(rig, dx: 12, .changed); spin(0.008) }
        scroll(rig, dx: 0, .cancelled)
        spin(0.5)
        check(rig.controller.selectedFeature == .aiUsage && rig.controller.swipeProgress == 0, "a short swipe settles back")
        check(offset(rig) == 0, "and leaves the cards exactly in place, got \(offset(rig) ?? -1)")

        scroll(rig, dx: 2, .began)
        scroll(rig, dx: 0, .ended)
        spin(0.3)
        check(offset(rig) == 0 && rig.controller.selectedFeature == .aiUsage, "a touch without a swipe does nothing")

        scroll(rig, dx: 0, dy: -4, .began)
        for _ in 0..<10 { scroll(rig, dx: 2, dy: -12, .changed) }
        scroll(rig, dx: 0, .ended)
        spin(0.3)
        check(rig.controller.selectedFeature == .aiUsage && rig.controller.swipeProgress == 0, "a vertical scroll never switches views")

        scroll(rig, dx: 4, .began)
        for _ in 0..<4 { scroll(rig, dx: 12, .changed) }
        rig.controller.collapse()
        scroll(rig, dx: 12, .changed)
        scroll(rig, dx: 0, .ended)
        spin(0.4)
        check(!rig.controller.isOpen && rig.controller.swipeProgress == 0, "closing the island mid-swipe leaves nothing behind")
        show(rig, .calendar)
        swipe(rig, 1)
        check(rig.controller.selectedFeature == .music, "and the next swipe works")
    }

    /// Swipes faster than the transitions.
    private static func rapidSwipes(_ rig: Rig) {
        let views = rig.controller.navigableFeatures
        let index = views.firstIndex(of: .aiUsage)!
        show(rig, views[index + 1])
        for round in 1...5 {
            swipe(rig, 1, settle: 0.03)
            check(rig.controller.selectedFeature == .aiUsage, "rapid \(round): into AI Agents")
            swipe(rig, 1, settle: 0.03)
            check(rig.controller.selectedFeature == views[index - 1], "rapid \(round): out to the previous view")
            show(rig, views[index + 1])
        }
        spin(0.5)
        check(rig.controller.swipeProgress == 0, "nothing left leaning after rapid swipes")
    }

    private static func keyboard(_ rig: Rig) {
        func press(_ code: UInt16) {
            let arrows = code == 123 || code == 124
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: arrows ? [.numericPad, .function] : [], timestamp: 0,
                windowNumber: rig.window.debugPanel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code) else { return }
            rig.window.debugPanel.sendEvent(event)
            spin(0.35)
        }
        let views = rig.controller.navigableFeatures
        show(rig, views[0])
        for view in views.dropFirst() {
            press(124)
            check(rig.controller.selectedFeature == view, "→ goes to \(view.rawValue)")
        }
        for view in views.reversed().dropFirst() {
            press(123)
            check(rig.controller.selectedFeature == view, "← goes back to \(view.rawValue)")
        }
        show(rig, .aiUsage)
        swipe(rig, 1)
        press(124)
        check(rig.controller.selectedFeature == .aiUsage, "keys and swipes mix")
        press(53)
        check(!rig.controller.isOpen, "Escape closes the island")
    }
}
#endif
