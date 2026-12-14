import SwiftUI

/// Something that lives around the island rather than inside it, such as
/// FOX Companion.
///
/// A companion is drawn in the island's own panel (so it shares the island's
/// exact notch positioning), in its own view *behind* the island. It takes
/// no clicks itself: the window controller makes the area it reports in
/// `interactionRect()` right-clickable (for FOXNOTCH's menu).
/// Its view fills the panel canvas (`IslandController.canvasSize`)
/// with the notch centred horizontally at the top. It may read the island's
/// state but never changes it. The core knows nothing about any particular
/// companion.
@MainActor
protocol IslandCompanion: AnyObject {
    func makeView(island: IslandController) -> AnyView
    /// Where the companion is drawn right now, in canvas coordinates (origin
    /// top left, y down), or nil when it isn't shown.
    func interactionRect() -> CGRect?
}
