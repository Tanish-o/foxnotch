import CoreGraphics
import Foundation

/// What the fox knows about FOXNOTCH right now. It is rebuilt from the
/// island and music state on every frame; the fox never reaches into other
/// features directly.
struct FoxWorld: Equatable {
    enum IslandState: Equatable {
        /// Just the notch.
        case idle
        /// A live activity (e.g. the music pill) is around the notch.
        case live
        /// The island is open (music player, calendar…).
        case expanded
    }

    var island: IslandState
    /// Half the width the island is heading to (its target layout, not the
    /// mid-animation size), so the fox reacts as soon as the island moves.
    var islandHalfWidth: CGFloat
    /// Half the width of the panel the fox is drawn in; it never leaves it.
    var canvasHalfWidth: CGFloat

    var isMusicPlaying: Bool
    /// Track tempo when the player reports one (Apple Music's BPM field).
    /// `nil` means unknown: the fox then dances to a steady default beat.
    var tempoBPM: Double?
    /// A Focus-timer focus session is running: the fox keeps quiet company.
    var isFocusing = false
    /// An AI agent is working on a task (its live activity is active).
    var isAgentWorking = false
    /// On the charger (from the power source, then charger events).
    var isCharging = false
    /// No keyboard or mouse input for a while (Settings › idle behaviour).
    var isMacAway = false
    var personality: FoxPersonality = .balanced
    var idleStyle: FoxIdleStyle = .normal
    var intensity: FoxIntensity = .normal

    /// Space kept between the fox and the island's edge.
    static let edgeGap: CGFloat = 18
    /// How far from the island the fox roams.
    static let roamDistance: CGFloat = 92

    /// The fox may not stand where it would overlap the island (it would
    /// be hidden behind it). Walking *through* is fine: it passes behind
    /// the island like a tunnel.
    func isClear(_ x: CGFloat) -> Bool {
        // Walks stop within 0.6 pt of their spot, so allow 1 pt.
        abs(x) >= islandHalfWidth + Self.edgeGap - 1
    }

    /// The closest spot beside the island on the given side.
    func besideIsland(side: CGFloat, extra: CGFloat = 0) -> CGFloat {
        clamp(side.unitSign * (islandHalfWidth + Self.edgeGap + extra))
    }

    /// A random roaming spot on the given side.
    func randomRoamSpot(side: CGFloat) -> CGFloat {
        let near = islandHalfWidth + Self.edgeGap
        return clamp(side.unitSign * CGFloat.random(in: near...(near + Self.roamDistance)))
    }

    /// FOX Companion always lives to the right of the notch: every spot
    /// it picks is on the right, and it never walks into the left half.
    func clamp(_ x: CGFloat) -> CGFloat {
        let limit = canvasHalfWidth - 26
        return min(max(x, Self.minimumX), limit)
    }

    /// The leftmost the fox ever goes: just right of the notch's centre
    /// line (it may briefly pass behind a widening island).
    static let minimumX: CGFloat = 8
}

extension CGFloat {
    var unitSign: CGFloat { self < 0 ? -1 : 1 }
}
