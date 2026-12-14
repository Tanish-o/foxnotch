import SwiftUI

extension View {
    /// Soft coloured light behind a view: a blurred copy of the shape sits
    /// underneath. Used instead of `.shadow` so the glow composites cleanly
    /// inside the clipped island.
    func islandGlow<S: Shape>(_ shape: S, color: Color = Theme.purple, radius: CGFloat, opacity: Double = 0.6) -> some View {
        background(
            shape
                .fill(color)
                .blur(radius: radius)
                .opacity(opacity)
                .allowsHitTesting(false)
        )
    }
}
