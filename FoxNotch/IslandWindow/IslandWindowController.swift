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
            let timer = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updatePointer() }
            }
            RunLoop.main.add(timer, forMode: .common)
            trackingTimer = timer
        } else if !needed, let timer = trackingTimer {
            timer.invalidate()
            trackingTimer = nil
        }
    }
}
