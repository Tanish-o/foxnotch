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
    /// Where in the idle style's nap range this nap falls (0...1).
    private var napFraction = Double.random(in: 0...1)

    /// The situation the current behaviour was chosen for. When it changes,
    /// the brain asks for a new plan straight away.
    enum Situation: Equatable {
        case makeRoom
        case music
        /// An AI agent is working: sit beside the island and watch.
        case working
        /// Nobody at the Mac: curl up.
        case away
        case calm
    }

    func situation(for world: FoxWorld) -> Situation {
        if world.island == .expanded { return .makeRoom }
        if world.isMusicPlaying { return .music }
        if world.isAgentWorking { return .working }
        if world.isMacAway { return .away }
        return .calm
    }

    /// Quiet seconds before a nap (nil: stays awake). Charging makes it
    /// cosier, so a little sooner.
    private func sleepAfter(_ world: FoxWorld) -> TimeInterval? {
        guard let range = world.idleStyle.napDelay else { return nil }
        let delay = range.lowerBound + (range.upperBound - range.lowerBound) * napFraction
        return world.isCharging ? delay * 0.7 : delay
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

        case .working:
            calmSince = now
            let spot = world.besideIsland(side: side, extra: 4)
            if abs(x - spot) > 2 || !world.isClear(x) {
                return FoxSequence("watchWork", [
                    FoxWalk(name: "goWatch", speed: 60) { $0.besideIsland(side: side, extra: 4) },
                    FoxWatchWork(),
                ])
            }
            return FoxWatchWork()

        case .away:
            let bed = world.besideIsland(side: side, extra: 6)
            return FoxSequence("away", [FoxWalk(to: bed), FoxSleep()])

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
            if let sleepAfter = sleepAfter(world), now.timeIntervalSince(calmSince) > sleepAfter {
                let bed = world.besideIsland(side: side, extra: 6)
                return FoxSequence("goToSleep", [FoxWalk(to: bed), FoxSleep()])
            }
            return roam(side: side, fox: fox, world: world)
        }
    }

    /// Called when something wakes the fox up (music, the island opening).
    func noteActivity(at now: Date) {
        calmSince = now
        napFraction = .random(in: 0...1)
    }

    private func roam(side: CGFloat, fox: FoxBody, world: FoxWorld) -> FoxBehaviour {
        let roll = Double.random(in: 0..<1)
        if world.isFocusing {
            // Focus session: quiet company, no wandering about (and the
            // calm frame rate).
            return roll < 0.75 ? FoxSit(duration: .random(in: 15...30)) : FoxIdle(duration: .random(in: 3...6))
        }
        let odds = RoamOdds(world)
        // Rests last longer when calm or charging.
        let rest = (world.intensity == .calm ? 1.5 : 1) * (world.isCharging ? 1.4 : 1)
        if roll < odds.walk {
            // Wander (always on the right of the notch).
            return FoxWalk(to: world.randomRoamSpot(side: side))
        }
        if roll < odds.walk + odds.hop { return FoxExcited() }
        let rest1 = odds.walk + odds.hop
        switch (roll - rest1) / max(0.001, 1 - rest1) {
        case ..<0.36:
            return FoxSit(duration: .random(in: 5...12) * rest)
        case ..<0.62:
            return FoxLookAround()
        case ..<0.74:
            return FoxTurn()
        default:
            return FoxIdle(duration: .random(in: 1.5...4.5) * rest)
        }
    }

    /// How often the fox wanders and hops, by personality and intensity.
    struct RoamOdds {
        var walk: Double
        var hop: Double

        init(_ world: FoxWorld) {
            switch world.personality {
            case .shy: walk = 0.15; hop = 0
            case .balanced: walk = 0.40; hop = 0
            case .playful: walk = 0.52; hop = 0.06
            }
            switch world.intensity {
            case .calm: walk *= 0.6; hop = 0
            case .normal: break
            case .lively: walk = min(0.7, walk * 1.25); hop += 0.03
            }
            if world.isCharging { walk *= 0.6 }
        }
    }
}
