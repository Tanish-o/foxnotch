import Foundation

// The everyday behaviours: idle, walking, turning, sitting, looking around
// and sleeping.

/// Standing still: breathing, a lazy tail, an occasional ear twitch.
final class FoxIdle: FoxBehaviour {
    let name = "idle"
    let frameRate = FoxFrameRate.calm
    private let duration: Double
    /// Seconds over which leftover music bounce fades out (wind-down).
    private let settle: Double

    init(duration: Double, settle: Double = 0) {
        self.duration = duration
        self.settle = settle
    }

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 0
        fox.targets.sleep = 0
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        let fade = settle > 0 ? max(0, 1 - time / settle) : 0
        fox.pose.bob = CGFloat(sin(time * 2.2) * 0.35) - CGFloat(abs(sin(time * 6)) * 2 * fade)
        fox.pose.tailWag = CGFloat(sin(time * 1.6) * 0.12 + sin(time * 9) * 0.25 * fade)
        fox.pose.earFlick = time.truncatingRemainder(dividingBy: 3.7) < 0.15 ? 1 : 0
        return time >= duration
    }
}

/// Walks (or trots) to a spot, turning first if needed. Speeds up and
/// slows down gently, and the leg cycle matches the ground speed so the paws
/// don't slide.
final class FoxWalk: FoxBehaviour {
    let name: String
    let frameRate = FoxFrameRate.motion
    private let destination: (FoxWorld) -> CGFloat
    private let speed: CGFloat
    private var speedNow: CGFloat = 0

    /// - Parameter destination: re-evaluated every frame, so the target
    ///   follows the island if it changes size while the fox is walking.
    init(name: String = "walk", speed: CGFloat = 24, to destination: @escaping (FoxWorld) -> CGFloat) {
        self.name = name
        self.speed = speed
        self.destination = destination
    }

    convenience init(to x: CGFloat, speed: CGFloat = 24) {
        self.init(speed: speed) { _ in x }
    }

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 0
        fox.targets.sleep = 0
        speedNow = 0
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        // Get up before walking off.
        guard fox.pose.sit < 0.25, fox.pose.sleep < 0.1 else { return false }

        let target = destination(world)
        let distance = target - fox.pose.x
        if abs(distance) < 0.6 {
            fox.targets.walkAmount = 0
            fox.pose.bob = 0
            return true
        }
        // Turn on the spot first.
        guard fox.face(distance) else {
            fox.targets.walkAmount = 0
            return false
        }

        let running = speed > 50
        // Ease in, and ease out over the last few points.
        let cruise = min(speed, max(6, abs(distance) * 3))
        speedNow += (cruise - speedNow) * CGFloat(min(1, dt * 5))
        let step = min(abs(distance), speedNow * CGFloat(dt))
        fox.pose.x += step * distance.unitSign

        // One stride covers ~11 pt walking, ~20 pt running.
        let stride: Double = running ? 20 : 11
        fox.pose.walkPhase += Double(step) / stride * 2 * .pi
        fox.targets.walkAmount = running ? 1.25 : 1
        fox.targets.tailLift = running ? 0.25 : 0.1
        let phase = fox.pose.walkPhase
        fox.pose.bob = CGFloat(abs(sin(phase)) * (running ? 1.6 : 0.7)) * -1
        fox.pose.lift = running ? CGFloat(max(0, sin(phase * 2)) * 1.2) : 0
        fox.pose.tailWag = CGFloat(sin(phase) * 0.14)
        return false
    }
}

/// Turns around on the spot with a little hop.
final class FoxTurn: FoxBehaviour {
    let name = "turn"
    let frameRate = FoxFrameRate.motion
    private var direction: CGFloat = 1

    func begin(_ fox: FoxBody, world: FoxWorld) {
        direction = -fox.targets.facing
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        fox.face(direction) && time > 0.2
    }
}

/// Sits down. With no duration it sits until something else comes up.
final class FoxSit: FoxBehaviour {
    let name: String
    let frameRate = FoxFrameRate.calm
    private let duration: Double?
    private let faceTowardsIsland: Bool

    init(duration: Double?, faceTowardsIsland: Bool = false, name: String = "sit") {
        self.duration = duration
        self.faceTowardsIsland = faceTowardsIsland
        self.name = name
    }

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 1
        fox.targets.sleep = 0
        if faceTowardsIsland { fox.face(-fox.pose.x) }
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        fox.pose.bob = CGFloat(sin(time * 2) * 0.3)
        fox.pose.tailWag = CGFloat(sin(time * 1.2) * 0.08)
        // Now and then, glance up at the island.
        let cycle = time.truncatingRemainder(dividingBy: 6)
        fox.targets.headTilt = cycle > 3.5 && cycle < 5 ? -0.18 : 0
        fox.pose.earFlick = time.truncatingRemainder(dividingBy: 4.3) < 0.15 ? 1 : 0
        if let duration { return time >= duration }
        return false
    }
}

/// Looks around: sniffs the air, peeks down, glances behind, turns back.
final class FoxLookAround: FoxBehaviour {
    let name = "lookAround"
    let frameRate = FoxFrameRate.calm
    private var startFacing: CGFloat = 1

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 0
        startFacing = fox.targets.facing
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        fox.pose.bob = CGFloat(sin(time * 2.2) * 0.3)
        switch time {
        case ..<0.9: fox.targets.headTilt = -0.3           // nose up, sniff
        case ..<1.7: fox.targets.headTilt = 0.22           // peek down
        case ..<2.6: fox.targets.headTilt = 0; fox.face(-startFacing)  // look behind
        case ..<3.4: fox.targets.headTilt = -0.12
        default: fox.face(startFacing)
        }
        fox.pose.earFlick = (time > 0.3 && time < 0.45) || (time > 2.0 && time < 2.15) ? 1 : 0
        return time > 3.9
    }
}

/// Curls up and sleeps until something wakes it.
final class FoxSleep: FoxBehaviour {
    let name = "sleep"
    let frameRate = FoxFrameRate.resting

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 1
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        // Sit, yawn-pause, then curl up.
        if time > 1.2 { fox.targets.sleep = 1 }
        fox.pose.bob = 0
        fox.pose.tailWag = 0
        fox.pose.zzz += dt
        return false
    }
}

/// An AI agent is working: sits beside the island, facing it, attentive.
/// Small nods as if following along, an ear flick now and then, the tail
/// swaying slowly. Calm frame rate; it lasts until the work stops.
final class FoxWatchWork: FoxBehaviour {
    let name = "watchWork"
    let frameRate = FoxFrameRate.calm

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sit = 1
        fox.targets.sleep = 0
        fox.targets.tailLift = 0.12
        fox.face(-fox.pose.x)
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        fox.face(-fox.pose.x)
        fox.pose.bob = CGFloat(sin(time * 2) * 0.3)
        // Reading along: a small nod every couple of seconds, looking up at
        // the island in between.
        let cycle = time.truncatingRemainder(dividingBy: 2.6)
        fox.targets.headTilt = cycle < 0.5 ? 0.12 : -0.1
        fox.pose.tailWag = CGFloat(sin(time * 1.4) * 0.14)
        fox.pose.earFlick = time.truncatingRemainder(dividingBy: 5.3) < 0.14 ? 1 : 0
        return false
    }
}
