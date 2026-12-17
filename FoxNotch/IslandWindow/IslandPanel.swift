import AppKit
import SwiftUI

/// A borderless, transparent, non-activating panel that sits above the menu
/// bar on every Space, including over full-screen apps. It never activates
/// FOXNOTCH. It takes keyboard focus only while the island is open *and*
/// the user asked for it (clicked inside the island or opened it with its
/// shortcut), for the arrow keys and Escape; hovering never takes focus,
/// and focus goes back to the app you were using when the island closes.
final class IslandPanel: NSPanel {
    /// Set while the island is open; otherwise the panel can't become key.
    var allowsKeyFocus = false
    /// Keys nothing inside the island handled. Returns true if used.
    var onKey: ((NSEvent) -> Bool)?

    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        // Never hidden with the app (e.g. Hide Others) or by deactivation.
        canHide = false
        animationBehavior = .none
        // Above the menu bar so the island can cover the notch area.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        // On every Space and over full-screen apps; `.stationary` keeps it
        // fixed while desktops slide past (and out of Mission Control).
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // No appearance of its own: it inherits the app's (Settings ›
        // Appearance, via AppearanceManager), and the island's Theme
        // colours resolve from it.
    }

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // A click inside the open island means "I'm using the island": take
        // keyboard focus (without activating FOXNOTCH) so the arrow keys work.
        if event.type == .leftMouseDown, allowsKeyFocus, !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }

    /// Reached only by keys no view inside the island handled.
    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    /// Borderless windows are normally kept below the menu bar; the island
    /// must be allowed to sit at the very top of the screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Lets the first click act immediately even though the panel never becomes
/// key, so island buttons respond on the first press. A right-click (or
/// Control-click) on the island shows FOXNOTCH's menu instead.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    /// FOXNOTCH's menu, built fresh for each right-click.
    var contextMenu: (() -> NSMenu?)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenu?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        // Control-click is a secondary click; it must not also open the island.
        if event.modifierFlags.contains(.control), let menu = contextMenu?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.mouseDown(with: event)
        }
    }

    /// The panel covers the notch, so AppKit reports a top safe-area inset
    /// for it. The island must be drawn from the very top of the screen, so
    /// SwiftUI must not lay the content out below that inset.
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
}

/// The panel's content: the companion behind, the island on top. Over the
/// companion (outside the island) it takes the clicks itself: a right-click
/// or Control-click shows FOXNOTCH's menu, a plain click does nothing.
final class IslandContainerView: NSView {
    /// The companion's area in canvas coordinates (top left, y down).
    var companionRect: () -> CGRect? = { nil }
    /// True if a point (in this view) is over the island.
    var isOverIsland: (NSPoint) -> Bool = { _ in false }
    var contextMenu: (() -> NSMenu?)?

    func isOverCompanion(_ point: NSPoint) -> Bool {
        guard let rect = companionRect() else { return false }
        let flipped = NSPoint(x: point.x, y: bounds.height - point.y)
        return rect.contains(flipped) && !isOverIsland(point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the superview's coordinates.
        let local = convert(point, from: superview)
        if isOverCompanion(local) { return self }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) { showMenu(event) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { showMenu(event) }
    }

    private func showMenu(_ event: NSEvent) {
        guard let menu = contextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

/// Hosts a companion (e.g. FOX Companion) inside the island panel, behind
/// the island. It is its own hosting view so that its frame-by-frame
/// animation redraws only itself, never the island's layout. It never takes
/// clicks itself (see `IslandContainerView`).
final class CompanionHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
}
