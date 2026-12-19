import SwiftUI

/// The signature always-on purple glow. Two blurred copies of the island
/// shape sit behind the island, so only light spilling past its edges
/// is visible. Strength changes are animated, never flashed.
struct IslandGlowView: View {
    var layout: IslandLayout
    var floating: Bool
    /// User intensity from Settings, 0...1.
    var intensity: Double
    /// What the Mac is doing (Smart Reactive Island).
    var mood: IslandMood = .neutral
    /// The island's own animation (spring, Reduce Motion aware). Mood
    /// changes use it too, so the glow reacts in the same frame as the
    /// island and settles with it, never on a separate, slower clock.
    var animation: Animation = .smooth(duration: 0.25)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        let style = MoodStyle(mood)
        let breathes = style.breath > 0 && !reduceMotion
            && EnergyMonitor.shared.animationsRunning && !EnergyMonitor.shared.isSaving
        let shape = IslandShape(topRadius: layout.topRadius, bottomRadius: layout.bottomRadius, floating: floating)

        // Geometry (size, radii) and the layout's own strength follow the
        // island's animation only, so the glow always moves exactly with the
        // island. Mood colour/strength and breathing are animated in scoped
        // `animation(_:body:)` blocks that touch only colour and opacity: a
        // whole-subtree `.animation(value: mood)` used to animate the frame
        // too, so on collapse the wide blurred glow lagged behind the
        // shrinking island and leaked purple across the top of the screen.
        // Colour and strength use the island's animation, so a state change
        // and the glow's response start and finish together.
        let moodAnimation = animation
        let base = max(0, min(1, intensity)) * layout.glowStrength
        ZStack {
            // Wide, soft ambient light.
            shape
                .animation(moodAnimation) { $0.foregroundStyle(style.color) }
                .frame(width: layout.size.width, height: layout.size.height)
                .blur(radius: 26)
                .opacity(0.75 * base * layout.glowSpread)
                .animation(moodAnimation) { $0.opacity(style.strength * style.spread) }
            // Tight inner rim light.
            shape
                .animation(moodAnimation) { $0.foregroundStyle(style.rim) }
                .frame(width: layout.size.width, height: layout.size.height)
                .blur(radius: 7)
                .opacity(0.8 * base)
                .animation(moodAnimation) { $0.opacity(style.strength) }
        }
        .compositingGroup()
        // Breathing is the layer's opacity only: no re-layout, no re-blur.
        .animation(breathes ? .easeInOut(duration: style.period).repeatForever(autoreverses: true) : animation) {
            $0.opacity(breathes && breathing ? 1 - style.breath : 1)
        }
        .onChange(of: breathes, initial: true) { _, on in breathing = on }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// How each mood colours the glow. Changes are animated; only music, AI
/// work and low battery breathe, slowly.
private struct MoodStyle {
    var color = Theme.purple
    var rim = Theme.glowLight
    /// Multiplies the glow's strength.
    var strength = 1.0
    /// Multiplies the ambient light's spread.
    var spread = 1.0
    /// How far the glow dims at the bottom of a breath (0: steady).
    var breath = 0.0
    var period = 2.0

    init(_ mood: IslandMood) {
        switch mood {
        case .neutral: break
        case .idle:
            strength = 0.7
            spread = 0.8
        case .music:
            breath = 0.22
            period = 2.4
        case .working:
            rim = Color(red: 0.86, green: 0.76, blue: 1.0)
            breath = 0.3
            period = 1.5
        case .success:
            color = Theme.positive
            rim = Color(red: 0.55, green: 0.92, blue: 0.68)
            strength = 1.1
        case .energy:
            color = Color(red: 0.2, green: 0.75, blue: 0.55)
            rim = Color(red: 0.6, green: 0.95, blue: 0.8)
        case .lowBattery:
            color = Theme.warning
            rim = Color(red: 1.0, green: 0.78, blue: 0.45)
            strength = 0.9
            breath = 0.25
            period = 3
        case .focus:
            strength = 0.55
            spread = 0.6
        case .adjusting:
            rim = .white.opacity(0.85)
            strength = 0.9
        }
    }
}
