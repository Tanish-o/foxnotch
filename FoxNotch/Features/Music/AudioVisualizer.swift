import SwiftUI

/// Purple bar visualizer.
///
/// macOS has no public API for another app's audio levels without screen or
/// audio recording permission, so the bars are an animation driven by the
/// play state, not a real spectrum.
///
/// Performance: the bars are one `Canvas`, redrawn at most 30 times a
/// second while playing (15 in Low Power Mode), with the motion computed from the clock (smoothly
/// interpolated noise). There is no continuous SwiftUI animation, which
/// would re-render the island at the display's full refresh rate (120 Hz on
/// ProMotion). While paused the timeline stops and nothing is redrawn; only
/// the short settle when playback starts or stops is animated.
struct AudioVisualizer: View {
    var isPlaying: Bool
    var barCount: Int = 4
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Half the frame rate in Low Power Mode; stopped while nobody can
        // see it (displays asleep, screen saver, Mac locked). With Reduce
        // Motion the bars hold still (raised while playing, resting when not).
        let energy = EnergyMonitor.shared
        TimelineView(.animation(minimumInterval: 1.0 / energy.frameRate(30),
                                paused: !isPlaying || !energy.animationsRunning || reduceMotion)) { context in
            AudioVisualizerBars(
                time: context.date.timeIntervalSinceReferenceDate,
                level: isPlaying ? 1 : 0,
                barCount: barCount,
                barWidth: barWidth,
                spacing: spacing
            )
            .animation(.easeOut(duration: 0.3), value: isPlaying)
        }
        .accessibilityHidden(true)
    }
}

/// Draws the bars. Only `level` (playing 1, resting 0) is animatable, so the
/// start/stop settle eases while the per-frame motion comes from `time`.
private struct AudioVisualizerBars: View, Animatable {
    var time: TimeInterval
    var level: Double
    let barCount: Int
    let barWidth: CGFloat
    let spacing: CGFloat

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    /// Seconds between new random targets for each bar.
    private static let step: TimeInterval = 0.18
    private static let rest: Double = 0.22
    private static let gradient = Gradient(colors: [Theme.purpleLight, Theme.purple, Theme.purpleDeep])

    var body: some View {
        Canvas { gc, size in
            let total = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
            var x = (size.width - total) / 2
            let shading = GraphicsContext.Shading.linearGradient(
                Self.gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
            )
            for index in 0..<barCount {
                let height = size.height * CGFloat(Self.rest + (target(index) - Self.rest) * level)
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
                gc.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: shading)
                x += barWidth + spacing
            }
        }
    }

    /// Height (0…1) of a bar now: eased between two random values.
    private func target(_ index: Int) -> Double {
        let position = time / Self.step
        let tick = position.rounded(.down)
        let f = position - tick
        let eased = f * f * (3 - 2 * f)
        let a = noise(UInt64(max(tick, 0)), index)
        let b = noise(UInt64(max(tick, 0)) &+ 1, index)
        let random = a + (b - a) * eased
        // Middle bars run a little taller, like a real spectrum.
        let center = 1 - abs(Double(index) - Double(barCount - 1) / 2) / Double(barCount)
        return 0.2 + 0.8 * random * (0.6 + 0.4 * center)
    }

    /// Cheap deterministic noise per bar and tick.
    private func noise(_ tick: UInt64, _ index: Int) -> Double {
        var x = tick &* 6364136223846793005 &+ UInt64(index + 1) &* 1442695040888963407
        x ^= x >> 29
        x = x &* 0xBF58476D1CE4E5B9
        x ^= x >> 32
        return Double(x % 1000) / 1000
    }
}
