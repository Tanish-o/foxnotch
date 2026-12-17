import SwiftUI

/// A fox of its own for previews (the welcome): its own brain and timeline,
/// never the companion beside the notch, so nothing done here changes the
/// real fox. It runs the real behaviours (roaming, napping, dancing) and
/// the real reactions, in a small stage with a notch drawn in.
@MainActor
@Observable
final class FoxPreviewModel {
    let brain = FoxBrain()
    /// The stage pretends music is playing: the fox dances, as it does
    /// beside the notch while Music or Spotify plays.
    var musicPlaying = false
    /// Held still (the "Animate the fox" switch off).
    var paused = false

    /// Plays one of the fox's real reactions to a Mac event.
    func play(_ demo: Demo) {
        brain.react(demo.reaction)
    }

    enum Demo: String, CaseIterable, Identifiable {
        case hello, charging, muted, device

        var id: String { rawValue }

        var title: String {
            switch self {
            case .hello: "Say hello"
            case .charging: "Charger plugged in"
            case .muted: "Sound muted"
            case .device: "Headphones connect"
            }
        }

        var symbol: String {
            switch self {
            case .hello: "hand.wave.fill"
            case .charging: "bolt.fill"
            case .muted: "speaker.slash.fill"
            case .device: "headphones"
            }
        }

        /// The same reactions the fox plays for real events (from
        /// `FoxReactionMapper`), with generic wording.
        var reaction: FoxReaction {
            switch self {
            case .hello:
                FoxReaction(kind: .greeting, message: "Hi! I'm FOX.", symbol: "hand.wave.fill", tone: .positive)
            case .charging:
                FoxReaction(kind: .chargerConnected, message: "Charging!", symbol: "bolt.fill", tone: .positive)
            case .muted:
                FoxReactionMapper.reaction(for: .muted, deviceSymbol: nil)
                    ?? FoxReaction(kind: .muted, message: "Shh…", symbol: "speaker.slash.fill")
            case .device:
                FoxReaction(kind: .deviceConnected, message: "Hi, headphones!", symbol: "headphones")
            }
        }
    }
}

/// The stage: a dark menu bar strip with a notch, and the fox to its right.
struct FoxPreviewView: View {
    let model: FoxPreviewModel

    static let stageSize = CGSize(width: 440, height: 64)
    /// Where the fox stands: the bottom edge of the drawn menu bar.
    private static let ground: CGFloat = 44
    private static let notchHalfWidth: CGFloat = 56
    private static let scale: CGFloat = 1.0

    var body: some View {
        Group {
            if model.paused {
                let pose = model.brain.body.pose
                Canvas { gc, size in
                    Self.drawStage(in: &gc, size: size, notchHalfWidth: Self.notchHalfWidth)
                    FoxRenderer.draw(pose, in: &gc, origin: CGPoint(x: size.width / 2 + pose.x, y: Self.ground), scale: Self.scale)
                }
            } else {
                TimelineView(FoxTimelineSchedule(brain: model.brain)) { context in
                    let world = self.stageWorld
                    let pose = model.brain.step(now: context.date, world: world)
                    let bubble = model.brain.bubble
                    Canvas { gc, size in
                        Self.drawStage(in: &gc, size: size, notchHalfWidth: world.islandHalfWidth)
                        FoxRenderer.draw(pose, in: &gc, origin: CGPoint(x: size.width / 2 + pose.x, y: Self.ground), scale: Self.scale)
                        if let bubble {
                            FoxBubble.draw(bubble.reaction, age: bubble.age, in: &gc, canvas: size,
                                           foxX: pose.x, ground: Self.ground, world: world)
                        }
                    }
                }
            }
        }
        .frame(width: Self.stageSize.width, height: Self.stageSize.height)
        .accessibilityElement()
        .accessibilityLabel("Preview of FOX Companion")
        .accessibilityValue(model.paused ? "Holding still" : (model.musicPlaying ? "Dancing to music" : "Moving about"))
    }

    /// With "music" on, a small player pill widens the notch, as in the
    /// real island.
    private var stageWorld: FoxWorld {
        FoxWorld(island: model.musicPlaying ? .live : .idle,
                 islandHalfWidth: model.musicPlaying ? Self.notchHalfWidth + 30 : Self.notchHalfWidth,
                 canvasHalfWidth: Self.stageSize.width / 2,
                 isMusicPlaying: model.musicPlaying,
                 tempoBPM: nil)
    }

    private static func drawStage(in gc: inout GraphicsContext, size: CGSize, notchHalfWidth: CGFloat) {
        // Menu bar band and the notch hanging from the top edge.
        let band = CGRect(x: 0, y: 0, width: size.width, height: ground)
        gc.fill(Path(band), with: .color(Color.white.opacity(0.06)))
        let notch = CGRect(x: size.width / 2 - notchHalfWidth, y: 0, width: notchHalfWidth * 2, height: ground - 6)
        gc.fill(Path(roundedRect: notch, cornerRadius: 10, style: .continuous), with: .color(.black))
        gc.stroke(Path(roundedRect: notch, cornerRadius: 10, style: .continuous),
                  with: .color(Theme.purple.opacity(0.35)), lineWidth: 1)
    }
}
