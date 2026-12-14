import AppKit

/// Where the island lives on a given screen, in global screen coordinates
/// (origin at the bottom-left of the primary display, like `NSEvent.mouseLocation`).
struct NotchGeometry: Equatable {
    /// Frame of the screen the island is on.
    var screenFrame: CGRect
    /// True when the screen has a physical camera housing (notch).
    var hasNotch: Bool
    /// Size of the collapsed island's body: the physical camera housing plus
    /// a small bleed (see `detect`), or the virtual notch on other screens.
    var notchSize: CGSize
    /// Gap between the top of the screen and the top of the island.
    /// Always 0 on notched screens.
    var topOffset: CGFloat
    /// Horizontal centre of the notch in global coordinates. Measured from
    /// the menu bar areas either side of the camera housing, not assumed to
    /// be the screen's centre.
    var notchMidX: CGFloat

    /// The y coordinate of the island's top edge.
    var islandTop: CGFloat { screenFrame.maxY - topOffset }

    /// The island floats free of the top edge (rounded on all sides).
    var isFloating: Bool { !hasNotch && topOffset > 0 }

    /// How far the island's walls sit outside the housing gap macOS reports,
    /// per side. The reported gap (`auxiliaryTopLeftArea.maxX` …
    /// `auxiliaryTopRightArea.minX`) is the *unobscured* menu bar either side,
    /// so the glass edge of the housing sits on or just inside it; with the
    /// walls exactly on that line, the hardware's own edge (and the 1-pixel
    /// anti-aliased seam) was what you saw, and the island read as a smaller
    /// shape tucked under the notch. 2 pt per side puts the island's outline
    /// fully outside the housing, so housing + island read as one shape.
    /// (Same allowance other open-source notch apps use: gap + 4 pt.)
    static let sideBleed: CGFloat = 2

    static let placeholder = NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        hasNotch: true,
        notchSize: CGSize(width: 189, height: 33),
        topOffset: 0,
        notchMidX: 756
    )

    /// Reads the notch from the screen's safe area. macOS reports the areas
    /// left and right of the camera housing as `auxiliaryTopLeftArea` and
    /// `auxiliaryTopRightArea`; the notch is the gap between them.
    /// - Parameter previous: the last geometry, so a temporarily hidden menu
    ///   bar (full-screen Spaces) doesn't shrink the island.
    static func detect(on screen: NSScreen, floatingOffset: CGFloat, previous: NotchGeometry? = nil) -> NotchGeometry {
        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top

        notch: if safeTop > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            // The notch is exactly the gap between the two auxiliary areas
            // (e.g. 663.5…848.5 on a 1512-pt-wide 14" MacBook Pro).
            let minX = left.maxX
            let maxX = right.minX
            let width = maxX - minX
            guard width > 40 else { break notch }
            // Height: the housing is `safeTop` tall (32 pt on a 14" MacBook
            // Pro), but the menu bar band below it is one point taller
            // (frame.maxY - visibleFrame.maxY = 33 pt). Using the housing
            // height left a 1 pt strip of menu bar under the island, so the
            // bottom edge didn't line up with the menu bar's. The island takes
            // the menu bar height (never less than the housing).
            let menuBar = frame.maxY - screen.visibleFrame.maxY
            var height = max(safeTop, min(menuBar, safeTop + 4))
            // In a full-screen Space the menu bar is hidden (menuBar ≈ 0):
            // keep the height measured while it was visible, so switching
            // desktops never resizes the island.
            if menuBar < safeTop, let previous, previous.hasNotch,
               previous.screenFrame == frame, previous.notchSize.height >= safeTop {
                height = previous.notchSize.height
            }
            return NotchGeometry(
                screenFrame: frame,
                hasNotch: true,
                notchSize: CGSize(width: width + 2 * sideBleed, height: height),
                topOffset: 0,
                notchMidX: (minX + maxX) / 2
            )
        }

        // No notch: a virtual island the height of the menu bar.
        let menuBarHeight = frame.maxY - screen.visibleFrame.maxY
        let height = menuBarHeight > 20 ? min(menuBarHeight, 34) : 28
        return NotchGeometry(
            screenFrame: frame,
            hasNotch: false,
            notchSize: CGSize(width: 190, height: height),
            topOffset: max(0, floatingOffset),
            notchMidX: frame.midX
        )
    }
}

extension NSScreen {
    var hasNotch: Bool { safeAreaInsets.top > 0 && auxiliaryTopLeftArea != nil }

    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    var isBuiltIn: Bool {
        guard let id = displayID else { return false }
        return CGDisplayIsBuiltin(id) != 0
    }

    /// The screen the island should appear on for a display preference.
    static func islandScreen(for choice: DisplayChoice) -> NSScreen? {
        let screens = NSScreen.screens
        switch choice {
        case .automatic:
            return screens.first(where: \.hasNotch)
                ?? screens.first(where: \.isBuiltIn)
                ?? screens.first
        case .primary:
            return screens.first
        }
    }
}
