import Foundation

/// Decides what the fox does next. This is the fox's personality; the
/// behaviours are its abilities.
///
/// Priorities, highest first:
/// 1. The island is open → move out of its way and sit beside it.
/// 2. Music is playing → get excited, go to a spot beside the island, dance.
/// 3. Music just stopped → let the groove fade out.
/// 4. Nothing has happened for a while → find a spot and sleep.
/// 5. Otherwise roam: wander, sit, look around, or just stand, with random
///    pauses.
///
/// The fox always stays to the right of the notch.
/// Reactions to Mac events (`FoxReactions`) are played by the brain on top
/// of this plan.
final class FoxPlanner {
    /// What the planner remembers between decisions.
    private var wasMusicPlaying = false
    private var calmSince = Date()
    private var sleepAfter = FoxPlanner.randomSleepDelay()

    /// The situation the current behaviour was chosen for. When it changes,
    /// the brain asks for a new plan straight away.
    enum Situation: Equatable {
        case makeRoom
        case music
        case calm
    }

    func situation(for world: FoxWorld) -> Situation {
        if world.island == .expanded { return .makeRoom }
        if world.isMusicPlaying { return .music }
        return .calm
    }

    func next(fox: FoxBody, world: FoxWorld, now: Date) -> FoxBehaviour {
        let x = fox.pose.x
        // Right of the notch, always.
        let side: CGFloat = 1
        defer { wasMusicPlaying = world.isMusicPlaying }

        switch situation(for: world) {
        case .makeRoom:
            calmSince = now
            // Trot to the nearest side of the open island and sit, facing it.
            if world.isClear(x), abs(x - world.besideIsland(side: side)) < 30, fox.pose.sit > 0.5 {
                return FoxSit(duration: nil, faceTowardsIsland: true, name: "waitBesideIsland")
            }
            return FoxSequence("moveAside", [
                FoxWalk(name: "moveAside", speed: 110) { $0.besideIsland(side: side) },
                FoxSit(duration: nil, faceTowardsIsland: true, name: "waitBesideIsland"),
            ])

        case .music:
            calmSince = now
            let spot = world.besideIsland(side: side, extra: 8)
            var steps: [FoxBehaviour] = []
            if !wasMusicPlaying { steps.append(FoxExcited()) }
            if abs(x - spot) > 2 || !world.isClear(x) {
                steps.append(FoxWalk(name: "goDance", speed: 60) { $0.besideIsland(side: side, extra: 8) })
            }
            steps.append(FoxDance())
            return FoxSequence("music", steps)

        case .calm:
            if wasMusicPlaying {
                // Groove fades out, then normal life resumes.
                calmSince = now
                return FoxIdle(duration: 2.2, settle: 1.6)
            }
            // Never linger where the island would hide it, or left of the
            // notch (e.g. a position from an older version).
            if !world.isClear(x) || x < FoxWorld.minimumX {
                return FoxWalk(speed: 60) { $0.besideIsland(side: side) }
            }
            if now.timeIntervalSince(calmSince) > sleepAfter {
                let bed = world.besideIsland(side: side, extra: 6)
                return FoxSequence("goToSleep", [FoxWalk(to: bed), FoxSleep()])
            }
            return roam(side: side, fox: fox, world: world)
        }
    }

    /// Called when something wakes the fox up (music, the island opening).
    func noteActivity(at now: Date) {
        calmSince = now
        sleepAfter = Self.randomSleepDelay()
    }

    private func roam(side: CGFloat, fox: FoxBody, world: FoxWorld) -> FoxBehaviour {
        let roll = Double.random(in: 0..<1)
        switch roll {
        case ..<0.40:
            // Wander (always on the right of the notch).
            return FoxWalk(to: world.randomRoamSpot(side: side))
        case ..<0.60:
            return FoxSit(duration: .random(in: 5...12))
        case ..<0.75:
            return FoxLookAround()
        case ..<0.82:
            return FoxTurn()
        default:
            return FoxIdle(duration: .random(in: 1.5...4.5))
        }
    }

    private static func randomSleepDelay() -> TimeInterval {
        .random(in: 75...130)
    }
}
