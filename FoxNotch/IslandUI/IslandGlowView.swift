import SwiftUI

/// The signature always-on purple glow. Two blurred copies of the island
/// shape sit behind the island, so only light spilling past its edges
/// is visible. Strength changes are animated, never flashed.
struct IslandGlowView: View {
    var layout: IslandLayout
    var floating: Bool
    /// User intensity from Settings, 0...1.
    var intensity: Double

    var body: some View {
        let strength = max(0, min(1, intensity)) * layout.glowStrength
        let shape = IslandShape(topRadius: layout.topRadius, bottomRadius: layout.bottomRadius, floating: floating)

        ZStack {
            // Wide, soft ambient light.
            shape
                .fill(Theme.purple)
                .frame(width: layout.size.width, height: layout.size.height)
                .blur(radius: 26)
                .opacity(0.75 * strength * layout.glowSpread)
            // Tight inner rim light.
            shape
                .fill(Theme.glowLight)
                .frame(width: layout.size.width, height: layout.size.height)
                .blur(radius: 7)
                .opacity(0.8 * strength)
        }
        .compositingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
