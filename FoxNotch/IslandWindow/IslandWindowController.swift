import AppKit
import SwiftUI

/// Places the island panel on the right screen and turns pointer movement
/// into hover state.
///
/// The panel ignores the mouse except while the pointer is over the island
/// or the companion (which take right-clicks for FOXNOTCH's menu), so the
/// transparent canvas around them never blocks the menu bar.
@MainActor
final class IslandWindowController {
    private let controller: IslandController
    private let settings: AppSettings
    private let panel: IslandPanel
    private let companion: IslandCompanion?
    private let container: IslandContainerView
    private let hosting: IslandHostingView<IslandRootView>

    private var monitors: [Any] = []
    private var trackingTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private(set) var isVisible = false
    private var swipe = IslandSwipeTracker()
    /// Events of a gesture whose axis isn't decided yet.
    private var heldScrolls: [NSEvent] = []

    init(controller: IslandController, settings: AppSettings, companion: IslandCompanion? = nil) {
        self.controller = controller
        self.settings = settings
        self.companion = companion
        panel = IslandPanel(contentRect: CGRect(origin: .zero, size: IslandController.canvasSize))

        let bounds = CGRect(origin: .zero, size: IslandController.canvasSize)
        container = IslandContainerView(frame: bounds)

        // Companion first, so the island is drawn over it.
        if let companion {
            let companionHost = CompanionHostingView(rootView: companion.makeView(island: controller))
            companionHost.sizingOptions = []
            companionHost.safeAreaRegions = []
            companionHost.frame = bounds
            companionHost.autoresizingMask = [.width, .height]
            container.addSubview(companionHost)
        }

        let root = IslandRootView(controller: controller, settings: settings)
        hosting = IslandHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        container.companionRect = { [weak companion] in companion?.interactionRect() }
        container.isOverIsland = { [weak self, weak container] point in
            guard let self, let container, let window = container.window else { return false }
            let screenPoint = window.convertPoint(toScreen: container.convert(point, to: nil))
            return self.controller.islandFrame.contains(screenPoint)
        }

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        // The panel belongs to every Space (`canJoinAllSpaces`), so switching
        // desktops needs nothing from us. Re-ordering it during the switch
        // (as this used to) interrupted the transition and could make the
        // island flicker or vanish. Only if macOS has actually taken it off
        // screen is it brought back, once the switch has finished.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, !self.panel.isVisible else { return }
                self.panel.orderFrontRegardless()
            }
        })

        panel.onKey = { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? false }
        }
        // Keyboard focus follows the island: allowed while it is open, taken
        // when it was opened from the keyboard, given back when it closes.
        observeChanges({ [controller] in [controller.isOpen, controller.wantsKeyFocus] }) { [weak self] _ in
            self?.updateKeyFocus()
        }

        observeChanges({ [settings] in settings.displayChoice }) { [weak self] _ in self?.layout() }
        observeChanges({ [settings] in settings.floatingIslandOffset }) { [weak self] _ in self?.layout() }
    }

    /// FOXNOTCH's menu, shown on a right-click on the island or the
    /// companion. Built fresh each time, so it always shows current state.
    var contextMenu: (() -> NSMenu?)? {
        didSet {
            container.contextMenu = contextMenu
            hosting.contextMenu = contextMenu
        }
    }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        layout()
        panel.orderFrontRegardless()
        startTracking()
        Log.island.info("Island shown")
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        panel.allowsKeyFocus = false
        stopTracking()
        panel.orderOut(nil)
        Log.island.info("Island hidden")
    }

    /// Re-reads screen geometry and moves the panel. Runs at launch and
    /// whenever displays, resolution or arrangement change.
    func layout() {
        guard let screen = NSScreen.islandScreen(for: settings.displayChoice) else {
            Log.island.error("No screen available for the island")
            return
        }
        let geometry = NotchGeometry.detect(
            on: screen, floatingOffset: settings.floatingIslandOffset, previous: controller.geometry
        )
        // Screen notifications also arrive when nothing about the notch
        // changed. Re-assigning identical geometry would rebuild the whole
        // island view (and restart its layout), so only real changes count.
        if geometry != controller.geometry {
            controller.geometry = geometry
        }

        let size = IslandController.canvasSize
        // Centred on the measured notch. The panel's top edge is the screen's
        // top edge; the island inside it is drawn from y = 0, so the island's
        // top is flush with the display and its bottom with the notch.
        let frame = CGRect(
            // Rounded to device pixels, not points, so a notch centre on a
            // half point (possible at 2x) isn't shifted by a pixel.
            x: ((geometry.notchMidX - size.width / 2) * screen.backingScaleFactor).rounded() / screen.backingScaleFactor,
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
        Log.island.info("Island on \(screen.localizedName, privacy: .public): screen \(NSStringFromRect(screen.frame), privacy: .public), visible \(NSStringFromRect(screen.visibleFrame), privacy: .public), safe top \(screen.safeAreaInsets.top), scale \(screen.backingScaleFactor), notch \(geometry.hasNotch) island body \(geometry.notchSize.width)x\(geometry.notchSize.height) (housing gap \((screen.auxiliaryTopRightArea?.minX ?? 0) - (screen.auxiliaryTopLeftArea?.maxX ?? 0))) at midX \(geometry.notchMidX), panel \(NSStringFromRect(frame), privacy: .public)")
    }

    // MARK: - Pointer tracking

    private func startTracking() {
        // Global monitors see the pointer while it is over other apps (the
        // panel ignores the mouse there). They need no special permission
        // for mouse-moved events.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointer() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.updatePointer() }
            return event
        }) {
            monitors.append(local)
        }
        // Two-finger swipes over the open island switch views. A local
        // monitor sees the panel's scroll events before its views do, so a
        // navigation swipe never also scrolls the content underneath.
        if let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            // Only a Bool leaves the closure: NSEvent isn't Sendable.
            let isConsumed = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleScroll(event, at: event.locationInWindow) { self.panel.sendEvent($0) } == nil
            }
            return isConsumed ? nil : event
        }) {
            monitors.append(scroll)
        }
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updatePointer()
                self.controller.handleClickOutside()
            }
        }) {
            monitors.append(clicks)
        }
        updatePointer()
    }

    private func stopTracking() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        trackingTimer?.invalidate()
        trackingTimer = nil
    }

    private func updatePointer() {
        let mouse = NSEvent.mouseLocation
        let inside = controller.islandFrame.contains(mouse)
        let overCompanion = !inside && isOverCompanion(mouse)
        let takesMouse = inside || overCompanion
        // Runs on every pointer move anywhere on screen: only touch the
        // window server when the value actually changes.
        if panel.ignoresMouseEvents == takesMouse {
            panel.ignoresMouseEvents = !takesMouse
        }
        controller.pointerChanged(inside: inside)
        // Over the companion the timer keeps checking, because the fox can
        // walk away from a pointer that isn't moving.
        updateTrackingTimer(needed: takesMouse || controller.isOpen)
    }

    // MARK: - View navigation

    /// Swipes: see `IslandSwipeTracker`. Returns nil to swallow the event.
    /// Held events that turn out to belong to the content go to `deliver`
    /// first, in order.
    private func handleScroll(_ event: NSEvent, at location: NSPoint, deliver: (NSEvent) -> Void) -> NSEvent? {
        guard event.window === panel, event.hasPreciseScrollingDeltas else { return event }
        guard controller.isOpen, !controller.isLauncherOpen else {
            if controller.swipeProgress != 0 { controller.swipeProgress = 0 }
            heldScrolls.removeAll()
            return event
        }
        let output: IslandSwipeTracker.Output
        if !event.momentumPhase.isEmpty {
            output = swipe.momentum(ended: event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled))
        } else if event.phase.contains(.began) {
            heldScrolls.removeAll()
            swipe.begin(room: scrollRoom(at: location))
            output = swipe.change(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY)
        } else if event.phase.contains(.changed) {
            output = swipe.change(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY)
        } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            output = swipe.end()
        } else {
            return event   // .mayBegin, or a mouse wheel without phases
        }

        if output == .hold {
            heldScrolls.append(event)
            return nil
        }
        let held = heldScrolls
        heldScrolls.removeAll()

        switch output {
        case .hold:
            return nil
        case .pass:
            held.forEach(deliver)
            return event
        case .consume(let progress):
            setSwipeProgress(progress)
            return nil
        case .navigate(let step):
            setSwipeProgress(0)
            if controller.navigate(by: step) {
                // A light tick on the trackpad, like snapping into place.
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            return nil
        }
    }

    private func setSwipeProgress(_ progress: CGFloat) {
        let value = controller.prefersReducedMotion ? 0 : progress
        guard value != controller.swipeProgress else { return }
        if value == 0 {
            withAnimation(.smooth(duration: 0.25)) { controller.swipeProgress = 0 }
        } else {
            controller.swipeProgress = value
        }
    }

    /// How far the content at a point can still scroll sideways (SwiftUI's
    /// horizontal scroll views are NSScrollViews).
    private func scrollRoom(at location: NSPoint) -> IslandSwipeTracker.ScrollRoom {
        guard let content = panel.contentView else { return .none }
        let point = content.superview?.convert(location, from: nil) ?? location
        var view = content.hitTest(point)
        while let current = view {
            if let scrollView = current as? NSScrollView, let document = scrollView.documentView,
               document.frame.width > scrollView.contentView.bounds.width + 1 {
                let visible = scrollView.contentView.bounds
                return .init(left: visible.minX > document.frame.minX + 1, right: visible.maxX < document.frame.maxX - 1)
            }
            view = current.superview
        }
        return .none
    }

    /// Arrow keys and Escape, once the island has keyboard focus.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard controller.isOpen,
              let command = IslandKeyCommand.command(keyCode: event.keyCode, modifiers: event.modifierFlags) else { return false }
        switch command {
        case .previousView:
            if !controller.navigate(by: -1) { NSSound.beep() }
        case .nextView:
            if !controller.navigate(by: 1) { NSSound.beep() }
        case .close:
            if controller.isLauncherOpen {
                withAnimation(.smooth(duration: 0.24)) { controller.closeLauncher() }
            } else {
                controller.collapse()
            }
        }
        return true
    }

    private func updateKeyFocus() {
        panel.allowsKeyFocus = isVisible && controller.isOpen
        if panel.allowsKeyFocus {
            if controller.wantsKeyFocus, !panel.isKeyWindow { panel.makeKey() }
        } else if panel.isKeyWindow {
            // Give keyboard focus back to the app the user was in. A
            // non-activating panel can't resign key on request; taking it
            // off screen and straight back (it can no longer become key)
            // returns focus, within the same frame.
            panel.orderOut(nil)
            if isVisible { panel.orderFrontRegardless() }
        }
    }

    /// Whether a screen point is over the companion as drawn now.
    private func isOverCompanion(_ point: NSPoint) -> Bool {
        guard let rect = companion?.interactionRect() else { return false }
        let frame = panel.frame
        let screenRect = CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        return screenRect.contains(point)
    }

    /// While the pointer is over the island, mouse-moved events go to the
    /// panel and may not reach the monitors, so a short-lived timer checks
    /// the pointer until it leaves and the island collapses. It does not run
    /// while the island is idle.
    private func updateTrackingTimer(needed: Bool) {
        if needed, trackingTimer == nil {
            // 20 checks a second (10 in Low Power Mode), with leeway so
            // macOS can batch the wake-ups with others.
            let rate = EnergyMonitor.shared.frameRate(20)
            let timer = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updatePointer() }
            }
            timer.tolerance = 0.25 / rate
            RunLoop.main.add(timer, forMode: .common)
            trackingTimer = timer
        } else if !needed, let timer = trackingTimer {
            timer.invalidate()
            trackingTimer = nil
        }
    }
}

#if DEBUG
/// `--test-swipe` only: the real panel and views, unseen, driven by
/// scroll and key events the test makes.
extension IslandWindowController {
    var debugPanel: NSPanel { panel }

    func debugShowUnseen() {
        layout()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
    }

    /// Runs the event through the swipe handling as the event monitor does.
    /// Events left alone go straight to the scroller under `location`:
    /// made-up events carry no usable position for the window to route by.
    func debugScroll(_ event: NSEvent, at location: NSPoint) {
        let scroller = debugScroller(at: location)
        if let event = handleScroll(event, at: location, deliver: { scroller?.scrollWheel(with: $0) }) {
            scroller?.scrollWheel(with: event)
        }
    }

    func debugScroller(at location: NSPoint) -> NSScrollView? {
        var view = panel.contentView?.hitTest(location)
        while let current = view {
            if let scrollView = current as? NSScrollView { return scrollView }
            view = current.superview
        }
        return nil
    }
}
#endif
