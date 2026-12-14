import Foundation

// Music-reactive behaviours.
//
// FOXNOTCH has no access to the audio signal (macOS offers no public API for
// another app's audio without screen/audio recording permission), so there
// is no beat detection. The fox dances to the track's tempo when the player
// reports one (Apple Music's BPM field), otherwise to a steady default
// tempo. It cannot lock to the exact beat phase.

/// Music just started: two happy hops and a fast tail.
final class FoxExcited: FoxBehaviour {
    let name = "excited"
    let frameRate = FoxFrameRate.motion
    private let hop = 0.34

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 0
        fox.targets.sleep = 0
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        // Wait until it is up on its feet.
        guard fox.pose.sleep < 0.2 else { return false }
        fox.targets.happy = 1
        fox.targets.tailLift = 0.5
        fox.pose.tailWag = CGFloat(sin(time * 26) * 0.4)
        let t = time.truncatingRemainder(dividingBy: hop)
        fox.pose.lift = time < hop * 2 ? CGFloat(sin(t / hop * .pi) * 7) : 0
        fox.pose.squash = time < hop * 2 ? CGFloat(1 + sin(t / hop * .pi) * 0.06) : 1
        fox.pose.earFlick = t < 0.1 ? 1 : 0
        return time >= hop * 2 + 0.15
    }
}

/// Dances while music plays: bounces on every beat, tilts its head side to
/// side, swings its tail, lifts a front paw on alternate beats, and every
/// couple of bars does a hop-turn. Never finishes on its own; the planner
/// ends it when the music stops.
final class FoxDance: FoxBehaviour {
    let name = "dance"
    let frameRate = FoxFrameRate.motion
    /// Used when the player reports no tempo.
    static let defaultBPM: Double = 112

    private var beat: Double = 0
    private var home: CGFloat = 0
    private var lastTurnBar = 0

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 0
        fox.targets.sleep = 0
        home = fox.pose.x
        beat = 0
        lastTurnBar = 0
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        var bpm = world.tempoBPM ?? Self.defaultBPM
        // Very slow or fast tempos dance at half or double time.
        while bpm > 150 { bpm /= 2 }
        while bpm < 70 { bpm *= 2 }
        beat += dt * bpm / 60

        let phase = beat * .pi                 // one bounce per beat
        let bounce = abs(sin(phase))
        fox.pose.bob = CGFloat(-bounce * 3)
        fox.pose.squash = CGFloat(1 - 0.07 * (1 - bounce))  // squash at the bottom
        fox.targets.headTilt = 0                          // tilt is driven below
        fox.pose.headTilt = CGFloat(sin(phase) * 0.24)    // side to side each beat
        fox.pose.tailWag = CGFloat(sin(phase * 2) * 0.42)
        fox.targets.tailLift = 0.45
        fox.targets.happy = (Int(beat) / 4) % 2 == 0 ? 0.8 : 0.2
        // Alternate paws, raised on the off-beat.
        let pawSide: CGFloat = Int(beat) % 2 == 0 ? 1 : -1
        fox.pose.pawRaise = pawSide * CGFloat(max(0, sin(phase)))
        fox.pose.earFlick = beat.truncatingRemainder(dividingBy: 1) < 0.12 ? 1 : 0

        // A little side-step groove around its spot.
        let sway = CGFloat(sin(beat * .pi / 4) * 3)
        fox.pose.x += (world.clamp(home + sway) - fox.pose.x) * CGFloat(min(1, dt * 8))

        // Every two bars: hop and turn around.
        let bar = Int(beat / 8)
        if bar > lastTurnBar {
            lastTurnBar = bar
            fox.face(-fox.targets.facing)
        }
        fox.pose.lift = beat.truncatingRemainder(dividingBy: 8) > 7.5
            ? CGFloat(sin((beat.truncatingRemainder(dividingBy: 8) - 7.5) * 2 * .pi) * 5)
            : 0
        return false
    }
}
