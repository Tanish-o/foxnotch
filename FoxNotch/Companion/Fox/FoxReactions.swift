import Foundation

// FOX Companion's reactions to real Mac events: battery, charger, devices,
// volume, brightness and music, plus a hello when FOXNOTCH starts.
//
// Flow: an event (from the system-event monitors, the music state, or the
// launch) becomes a `FoxReaction`; the `FoxReactionQueue` decides whether it
// plays now, waits, or is skipped; the brain plays it with a
// `FoxReactionBehaviour` on top of the planner's normal life, then hands
// back to the planner. Nothing here polls: reactions only come from events.

/// One reaction: what happened, how it looks, and a short message.
struct FoxReaction: Equatable {
    enum Kind: String, Equatable, CaseIterable {
        case greeting
        case lowBattery, criticalBattery
        case chargerConnected, chargerDisconnected, fullyCharged
        case deviceConnected, deviceDisconnected
        case volumeUp, volumeDown, muted, unmuted
        case brighter, dimmer
        case newTrack, musicPaused
        case focusDone, breakOver
        case agentStarted, agentDone
    }

    /// How the message bubble is tinted.
    enum Tone: Equatable {
        case normal, positive, warning, critical
    }

    var kind: Kind
    /// Short text beside the fox; `nil` shows just the symbol.
    var message: String?
    /// SF Symbol shown in the bubble.
    var symbol: String?
    var tone: Tone = .normal

    /// Higher plays first and may interrupt lower (critical battery
    /// interrupts anything).
    var priority: Int {
        switch kind {
        case .criticalBattery: 100
        case .lowBattery: 80
        case .greeting: 70
        case .focusDone: 65
        case .agentDone: 45
        case .agentStarted: 32
        case .breakOver: 55
        case .chargerConnected, .chargerDisconnected, .fullyCharged: 60
        case .deviceConnected, .deviceDisconnected: 50
        case .newTrack, .musicPaused: 40
        case .muted, .unmuted: 30
        case .volumeUp, .volumeDown, .brighter, .dimmer: 10
        }
    }

    /// Small, frequent reactions are skipped while another plays rather
    /// than queued, so holding a key never builds a backlog.
    var waitsWhenBusy: Bool { priority >= 30 }

    /// The same reaction isn't repeated within this many seconds.
    var cooldown: TimeInterval {
        switch kind {
        case .volumeUp, .volumeDown: 2.5
        case .brighter, .dimmer: 3
        case .muted, .unmuted: 1
        case .deviceConnected, .deviceDisconnected: 3
        case .newTrack, .musicPaused: 4
        case .greeting: .infinity
        // AI agents start and finish turns often: a reaction now and then
        // is company, every turn would be noise.
        case .agentStarted: 300
        case .agentDone: 120
        default: 8
        }
    }

    /// How long the animation plays (after the fox has stepped clear of
    /// the island, if it had to).
    var duration: TimeInterval {
        switch kind {
        case .greeting: 3.4
        case .criticalBattery: 3.6
        case .lowBattery: 3.0
        case .fullyCharged: 2.6
        case .chargerConnected, .deviceConnected: 2.2
        case .chargerDisconnected, .deviceDisconnected: 1.9
        case .muted: 1.8
        case .unmuted: 1.2
        case .brighter, .dimmer: 1.6
        case .newTrack: 1.5
        case .musicPaused: 1.6
        case .focusDone: 2.6
        case .breakOver: 2.0
        case .agentStarted: 1.4
        case .agentDone: 2.2
        case .volumeUp: 0.7
        case .volumeDown: 0.8
        }
    }

    /// Reactions with the same key count as repeats of one another.
    var key: String { "\(kind.rawValue)|\(message ?? "")" }
}

/// Decides which reaction plays: one at a time, the most important first,
/// no repeats, no backlog.
final class FoxReactionQueue {
    /// Waiting to play (at most one: the most important that arrived).
    private(set) var pending: FoxReaction?
    private var pendingSince: Date = .distantPast
    private var lastAccepted: [String: Date] = [:]

    /// A waiting reaction older than this is stale and dropped.
    static let maxWait: TimeInterval = 5

    /// Offers a reaction. Returns false if it was dropped (a repeat, or a
    /// small one while something else is playing).
    @discardableResult
    func submit(_ reaction: FoxReaction, now: Date, playing: FoxReaction?) -> Bool {
        if let last = lastAccepted[reaction.key], now.timeIntervalSince(last) < reaction.cooldown {
            return false
        }
        if let playing, !reaction.waitsWhenBusy, !Self.interrupts(reaction, playing) {
            return false
        }
        if let pending, now.timeIntervalSince(pendingSince) < Self.maxWait, pending.priority > reaction.priority {
            return false
        }
        pending = reaction
        pendingSince = now
        lastAccepted[reaction.key] = now
        return true
    }

    /// The reaction to start now, if any.
    func take(now: Date, playing: FoxReaction?) -> FoxReaction? {
        guard let next = pending else { return nil }
        if now.timeIntervalSince(pendingSince) > Self.maxWait {
            pending = nil
            return nil
        }
        if let playing, !Self.interrupts(next, playing) { return nil }
        pending = nil
        return next
    }

    /// Only a clearly more important reaction cuts another short (critical
    /// battery over anything; low battery over volume…).
    static func interrupts(_ new: FoxReaction, _ playing: FoxReaction) -> Bool {
        new.priority >= playing.priority + 20
    }
}

/// Plays one reaction: steps clear of the island first if it is in the
/// way, then performs the reaction's animation, then finishes so the
/// planner takes over again.
final class FoxReactionBehaviour: FoxBehaviour {
    let reaction: FoxReaction
    var name: String { "react:\(reaction.kind.rawValue)" }
    let frameRate = FoxFrameRate.motion

    /// When the animation (and the bubble) started; nil while moving aside.
    private(set) var performingSince: Double?
    private var home: CGFloat = 0

    init(_ reaction: FoxReaction) {
        self.reaction = reaction
    }

    func begin(_ fox: FoxBody, world: FoxWorld) {
        fox.relax()
        fox.targets.sleep = 0
        fox.targets.sit = 0
        fox.pose.zzz = 0
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        // Wake up and get clear of the island before reacting.
        if performingSince == nil {
            let spot = world.besideIsland(side: 1)
            let blocked = !world.isClear(fox.pose.x)
            if fox.pose.sleep > 0.2 { return false }
            if blocked {
                fox.face(spot - fox.pose.x)
                if abs(fox.pose.facing - fox.targets.facing) < 0.12 {
                    let step = min(abs(spot - fox.pose.x), 130 * CGFloat(dt))
                    fox.pose.x += step * (spot - fox.pose.x).unitSign
                    fox.targets.walkAmount = 1.25
                    fox.pose.walkPhase += Double(step) / 20 * 2 * .pi
                }
                // Give up waiting after a while; react where it stands.
                if time < 2.5 { return false }
            }
            fox.targets.walkAmount = 0
            performingSince = time
            home = fox.pose.x
            fox.pose.earFlick = 1
        }
        let t = time - (performingSince ?? time)
        perform(fox, world: world, t: t, dt: dt)
        if t >= reaction.duration {
            fox.relax()
            fox.pose.squash = 1
            fox.pose.x = world.clamp(home)
            return true
        }
        return false
    }

    // MARK: - Animations

    private func perform(_ fox: FoxBody, world: FoxWorld, t: Double, dt: Double) {
        fox.pose.earFlick = t < 0.12 ? 1 : 0
        switch reaction.kind {
        case .greeting:
            // Turns to you, hops, and waves a paw.
            fox.face(-1)
            fox.targets.happy = t > 0.3 ? 1 : 0
            fox.targets.tailLift = 0.5
            fox.pose.tailWag = CGFloat(sin(t * 14) * 0.4)
            hops(fox, t: t, count: 1, height: 7)
            let waving = t > 0.5 && t < reaction.duration - 0.5
            fox.pose.pawRaise = waving ? CGFloat(0.6 + 0.4 * sin(t * 12)) : 0

        case .chargerConnected:
            fox.targets.happy = 1
            fox.targets.tailLift = 0.5
            fox.pose.tailWag = CGFloat(sin(t * 22) * 0.4)
            hops(fox, t: t, count: 2, height: 6)

        case .fullyCharged:
            // Sits up proudly, beaming, tail swishing.
            fox.targets.sit = 1
            fox.targets.happy = 1
            fox.targets.tailLift = 0.3
            fox.pose.tailWag = CGFloat(sin(t * 9) * 0.35)
            fox.pose.bob = CGFloat(-abs(sin(t * 5)) * 1.2)

        case .deviceConnected:
            // Excited hello towards the notch.
            fox.face(-1)
            fox.targets.happy = 0.8
            fox.targets.tailLift = 0.45
            fox.pose.tailWag = CGFloat(sin(t * 20) * 0.4)
            hops(fox, t: t, count: 2, height: 5)

        case .chargerDisconnected, .deviceDisconnected:
            // Notices: ears up, a look towards the notch, a little "hm".
            fox.face(-1)
            fox.pose.lift = t < 0.25 ? CGFloat(sin(t / 0.25 * .pi) * 3) : 0
            fox.targets.headTilt = t < 0.9 ? -0.15 : 0.12
            fox.targets.tailLift = 0

        case .lowBattery:
            // Tired and worried: sits, ears back, heavy eyes, droopy head.
            fox.targets.sit = 1
            fox.targets.worry = 0.75
            fox.targets.headTilt = 0.25
            fox.targets.tailLift = -0.35
            fox.pose.bob = CGFloat(sin(t * 1.8) * 0.5)

        case .criticalBattery:
            // Alarmed: stands, ears flat, shivers.
            fox.targets.worry = 1
            fox.targets.tailLift = -0.5
            fox.targets.headTilt = 0.1
            let shiver = t < reaction.duration - 0.4 ? CGFloat(sin(t * 70) * 0.9) : 0
            fox.pose.x = world.clamp(home + shiver)
            fox.pose.squash = CGFloat(1 - 0.03 * abs(sin(t * 35)))

        case .volumeUp:
            fox.targets.happy = 0.6
            fox.targets.tailLift = 0.3
            hops(fox, t: t, count: 1, height: 4)

        case .volumeDown:
            // A small duck.
            let dip = t < 0.6 ? sin(t / 0.6 * .pi) : 0
            fox.pose.squash = CGFloat(1 - 0.08 * dip)
            fox.targets.headTilt = 0.12

        case .muted:
            // Shh: sits, ears flat.
            fox.targets.sit = 0.7
            fox.targets.worry = 0.8
            fox.targets.headTilt = 0.18

        case .unmuted:
            // Ears pop up at the sound.
            fox.targets.happy = 0.5
            fox.targets.tailLift = 0.3
            fox.pose.earFlick = sin(t * 18) > 0 && t < 0.6 ? 1 : 0
            hops(fox, t: t, count: 1, height: 3)

        case .brighter:
            // Looks up at the light, squinting happily.
            fox.targets.headTilt = -0.35
            fox.targets.happy = 0.45
            fox.targets.tailLift = 0.3

        case .dimmer:
            // Settles into the dim, a little drowsy.
            fox.targets.sit = 0.6
            fox.targets.worry = 0.35
            fox.targets.headTilt = 0.15

        case .newTrack:
            // Perks up and nods along.
            fox.targets.happy = 0.6
            fox.targets.tailLift = 0.4
            fox.pose.headTilt = CGFloat(sin(t * 9) * 0.2)
            fox.pose.tailWag = CGFloat(sin(t * 14) * 0.3)

        case .musicPaused:
            // Stops and relaxes.
            fox.targets.sit = 1
            fox.targets.tailLift = 0
            fox.pose.bob = CGFloat(sin(t * 2) * 0.4)

        case .focusDone:
            // Cheers: turns to you, three happy hops, then a wave.
            fox.face(-1)
            fox.targets.happy = 1
            fox.targets.tailLift = 0.5
            fox.pose.tailWag = CGFloat(sin(t * 18) * 0.4)
            hops(fox, t: t, count: 3, height: 7)
            let waving = t > 1.1 && t < reaction.duration - 0.3
            fox.pose.pawRaise = waving ? CGFloat(0.6 + 0.4 * sin(t * 12)) : 0

        case .breakOver:
            // A long stretch, then ears up, ready to go.
            let stretch = t < 1.1 ? sin(t / 1.1 * .pi) : 0
            fox.pose.squash = CGFloat(1 - 0.08 * stretch)
            fox.targets.headTilt = t < 1.1 ? 0.25 : -0.12
            fox.targets.tailLift = t < 1.1 ? 0.1 : 0.4
            fox.pose.earFlick = t > 1.1 && t < 1.3 ? 1 : 0
            if t > 1.2 { hops(fox, t: t - 1.2, count: 1, height: 4) }

        case .agentStarted:
            // Curious: ears up, a look at the island, head cocked.
            fox.face(-1)
            fox.targets.headTilt = t < 0.6 ? -0.22 : CGFloat(-0.05 + 0.1 * sin(t * 3))
            fox.targets.tailLift = 0.25
            fox.pose.earFlick = (t < 0.12 || (t > 0.7 && t < 0.82)) ? 1 : 0

        case .agentDone:
            // Celebrates: two hops, beaming, tail swishing.
            fox.face(-1)
            fox.targets.happy = 1
            fox.targets.tailLift = 0.5
            fox.pose.tailWag = CGFloat(sin(t * 18) * 0.4)
            hops(fox, t: t, count: 2, height: 6)
        }
    }

    /// `count` hops at the start of the reaction.
    private func hops(_ fox: FoxBody, t: Double, count: Int, height: Double) {
        let hop = 0.32
        guard t < hop * Double(count) else {
            fox.pose.lift = 0
            fox.pose.squash = 1
            return
        }
        let phase = t.truncatingRemainder(dividingBy: hop) / hop
        fox.pose.lift = CGFloat(sin(phase * .pi) * height)
        fox.pose.squash = CGFloat(1 + sin(phase * .pi) * 0.05)
    }
}

/// Turns Mac events into reactions. Kept free of UI so it can be tested.
enum FoxReactionMapper {
    /// Brightness changes smaller than this (on the 0...1 slider scale)
    /// since the last reaction are ignored.
    static let brightnessThreshold = 0.12

    static func reaction(for change: SystemEvent.Change, deviceSymbol: String?) -> FoxReaction? {
        switch change {
        case .lowBattery(let percent):
            FoxReaction(kind: .lowBattery, message: "Battery low · \(percent)%", symbol: "battery.25percent", tone: .warning)
        case .criticalBattery(let percent):
            FoxReaction(kind: .criticalBattery, message: "Plug me in! \(percent)%", symbol: "battery.0percent", tone: .critical)
        case .chargerConnected:
            FoxReaction(kind: .chargerConnected, message: "Charging!", symbol: "bolt.fill", tone: .positive)
        case .chargerDisconnected:
            FoxReaction(kind: .chargerDisconnected, message: "Unplugged", symbol: "powerplug", tone: .normal)
        case .fullyCharged:
            FoxReaction(kind: .fullyCharged, message: "All charged up!", symbol: "battery.100percent", tone: .positive)
        case .deviceConnected(let name):
            FoxReaction(kind: .deviceConnected, message: "Hi, \(short(name))!", symbol: deviceSymbol ?? "dot.radiowaves.left.and.right")
        case .deviceDisconnected(let name):
            FoxReaction(kind: .deviceDisconnected, message: "Bye, \(short(name))", symbol: deviceSymbol ?? "dot.radiowaves.left.and.right")
        case .volumeUp:
            FoxReaction(kind: .volumeUp, symbol: "speaker.wave.3.fill")
        case .volumeDown:
            FoxReaction(kind: .volumeDown, symbol: "speaker.wave.1.fill")
        case .muted:
            FoxReaction(kind: .muted, message: "Shh…", symbol: "speaker.slash.fill")
        case .unmuted:
            FoxReaction(kind: .unmuted, symbol: "speaker.wave.2.fill")
        case .brightness:
            nil   // needs the previous level: see `FoxCompanion`
        }
    }

    /// Names in bubbles stay short ("Sam's AirPods Pro" → "AirPods Pro").
    static func short(_ name: String, limit: Int = 18) -> String {
        var name = name
        if let range = name.range(of: "’s ") ?? name.range(of: "'s ") {
            name = String(name[range.upperBound...])
        }
        return name.count > limit ? String(name.prefix(limit - 1)) + "…" : name
    }

    /// The launch greeting: a hello by time of day, with the user's first
    /// name from macOS when there is one (read locally, never stored).
    static func greeting(now: Date, firstName: String?, firstEver: Bool) -> FoxReaction {
        let name = firstName.map { ", \($0)" } ?? ""
        let message: String
        if firstEver {
            message = "Hi\(name)! I'm FOX."
        } else {
            switch Calendar.current.component(.hour, from: now) {
            case 5..<12: message = "Good morning\(name)!"
            case 12..<17: message = "Good afternoon\(name)!"
            case 17..<22: message = "Good evening\(name)!"
            default: message = "Hello\(name)!"
            }
        }
        return FoxReaction(kind: .greeting, message: message, symbol: "hand.wave.fill", tone: .positive)
    }
}
