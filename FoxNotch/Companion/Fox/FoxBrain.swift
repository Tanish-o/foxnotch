import Foundation
import SwiftUI

/// Runs the fox: steps the current behaviour, eases the pose so nothing
/// ever jumps, adds blinks, and asks the planner for the next behaviour when
/// one finishes or the situation changes (music starts or stops, the island
/// opens or closes).
///
/// It is driven by the view's timeline: one cheap `step` per frame, at the
/// frame rate the current behaviour asks for.
final class FoxBrain {
    let body = FoxBody()
    private let planner = FoxPlanner()

    private var behaviour: FoxBehaviour?
    private var behaviourStart: Date = .now
    private var situation: FoxPlanner.Situation?
    private var lastStep: Date?
    private var nextBlink: Date = .now.addingTimeInterval(3)

    /// Reactions to Mac events waiting to play.
    let reactions = FoxReactionQueue()
    /// The reaction playing now, if any.
    private var reaction: FoxReactionBehaviour?
    private var reactionStart: Date = .now

    /// What the speech bubble shows: the playing reaction and how long it
    /// has been performing (nil while the fox is still moving aside).
    var bubble: (reaction: FoxReaction, age: TimeInterval)? {
        guard let reaction, let since = reaction.performingSince, let lastStep else { return nil }
        return (reaction.reaction, lastStep.timeIntervalSince(reactionStart) - since)
    }

    /// The reaction playing now (for tests and the bubble).
    var currentReaction: FoxReaction? { reaction?.reaction }

    /// Offers a reaction to a Mac event. It plays at the next frame if
    /// nothing more important is playing.
    @discardableResult
    func react(_ new: FoxReaction, now: Date = .now) -> Bool {
        reactions.submit(new, now: now, playing: reaction?.reaction)
    }

    /// Seconds between frames for the current behaviour (calm intensity
    /// caps motion at 20 fps).
    var frameInterval: TimeInterval {
        let rate = reaction?.frameRate ?? behaviour?.frameRate ?? FoxFrameRate.calm
        return 1 / min(rate, maxFrameRate)
    }
    private var maxFrameRate: Double = FoxFrameRate.motion
    private var lastWorld: FoxWorld?

    /// How the fox feels right now, from what it is doing and why.
    var mood: FoxMood {
        if let kind = reaction?.reaction.kind { return FoxMood(reaction: kind) }
        if body.pose.sleep > 0.5 { return .sleeping }
        switch situation {
        case .music?: return .music
        case .working?: return .working
        default: break
        }
        if lastWorld?.isFocusing == true { return .focused }
        if lastWorld?.isCharging == true { return .charging }
        return .idle
    }

    var behaviourName: String { reaction?.name ?? behaviour?.name ?? "none" }

    #if DEBUG
    /// Debug snapshots: draw the pose as set, without running behaviours.
    var freezeForSnapshot = false
    #endif

    /// Advances the fox to `now` and returns the pose to draw.
    func step(now: Date, world: FoxWorld) -> FoxPose {
        #if DEBUG
        if freezeForSnapshot { return body.pose }
        #endif
        // Clamp the time step so a stall (sleep, a busy frame) never makes the
        // fox jump across the screen.
        let dt = min(max(now.timeIntervalSince(lastStep ?? now), 0), 0.1)
        lastStep = now
        lastWorld = world
        maxFrameRate = world.intensity == .calm ? 20 : FoxFrameRate.motion

        // A reaction to a Mac event plays on top of the plan: it starts at
        // once (or cuts a less important one short), and the plan resumes
        // fresh when it ends.
        if let next = reactions.take(now: now, playing: reaction?.reaction) {
            let playing = FoxReactionBehaviour(next)
            reaction = playing
            reactionStart = now
            planner.noteActivity(at: now)
            playing.begin(body, world: world)
        }
        if let playing = reaction {
            situation = planner.situation(for: world)
            ease(dt: dt)
            if playing.update(body, world: world, dt: dt, time: now.timeIntervalSince(reactionStart)) {
                reaction = nil
                start(planner.next(fox: body, world: world, now: now), at: now, world: world)
            }
            blink(now: now)
            var pose = body.pose
            pose.lift += (1 - abs(pose.facing)) * 2.5
            return pose
        }

        // Replan on a new situation, e.g. the island just opened.
        let newSituation = planner.situation(for: world)
        if newSituation != situation {
            if situation != nil, newSituation != .calm { planner.noteActivity(at: now) }
            situation = newSituation
            start(planner.next(fox: body, world: world, now: now), at: now, world: world)
        }
        if behaviour == nil {
            start(planner.next(fox: body, world: world, now: now), at: now, world: world)
        }

        ease(dt: dt)

        if let behaviour,
           behaviour.update(body, world: world, dt: dt, time: now.timeIntervalSince(behaviourStart)) {
            start(planner.next(fox: body, world: world, now: now), at: now, world: world)
        }

        blink(now: now)
        // Mid-turn the fox hops slightly, so the flip reads as a turn.
        var pose = body.pose
        pose.lift += (1 - abs(pose.facing)) * 2.5
        return pose
    }

    private func start(_ next: FoxBehaviour, at now: Date, world: FoxWorld) {
        behaviour = next
        behaviourStart = now
        next.begin(body, world: world)
    }

    /// Exponential easing towards the behaviour's targets. Frame-rate
    /// independent, so 6 fps asleep and 30 fps dancing feel the same.
    private func ease(dt: Double) {
        func approach(_ value: inout CGFloat, _ target: CGFloat, rate: Double) {
            value += (target - value) * CGFloat(1 - exp(-rate * dt))
        }
        let t = body.targets
        approach(&body.pose.facing, t.facing, rate: 11)
        approach(&body.pose.sit, t.sit, rate: 5)
        approach(&body.pose.sleep, t.sleep, rate: 2.2)
        approach(&body.pose.walkAmount, t.walkAmount, rate: 8)
        approach(&body.pose.headTilt, t.headTilt, rate: 6)
        approach(&body.pose.tailLift, t.tailLift, rate: 4)
        approach(&body.pose.happy, t.happy, rate: 6)
        approach(&body.pose.worry, t.worry, rate: 5)
        approach(&body.pose.squash, 1, rate: 10)
        approach(&body.pose.lift, 0, rate: 12)
        if body.pose.sleep < 0.05 { body.pose.zzz = 0 }
    }

    private func blink(now: Date) {
        if body.pose.sleep > 0.5 {
            body.pose.eyeOpen = 0
            return
        }
        let untilBlink = nextBlink.timeIntervalSince(now)
        if untilBlink <= -0.14 {
            nextBlink = now.addingTimeInterval(.random(in: 2.5...6))
            body.pose.eyeOpen = 1
        } else if untilBlink <= 0 {
            body.pose.eyeOpen = 0.1
        } else {
            body.pose.eyeOpen = 1
        }
    }
}

/// A timeline that ticks at whatever rate the fox currently needs: 30 fps
/// while it moves, 15 fps while calm, 6 fps asleep.
struct FoxTimelineSchedule: TimelineSchedule {
    let brain: FoxBrain
    /// Stretches every frame interval: 1 normally, 2 while saving energy
    /// (Low Power Mode), never below 4 fps.
    var slowdown: Double = 1

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next = startDate
        let slowdown = slowdown
        return AnyIterator {
            let date = next
            let interval = mode == .lowFrequency ? 1.0 : min(brain.frameInterval * slowdown, max(brain.frameInterval, 0.25))
            next = date.addingTimeInterval(interval)
            return date
        }
    }
}

/// The fox's mood: a name for what it is doing, derived from real state
/// (never shown as a fact about the Mac, only as the fox's own feeling).
enum FoxMood: String, CaseIterable {
    case idle, sleeping, happy, curious, working, music, charging, focused, celebrating, worried

    init(reaction kind: FoxReaction.Kind) {
        switch kind {
        case .focusDone, .agentDone, .fullyCharged: self = .celebrating
        case .greeting, .chargerConnected, .deviceConnected, .volumeUp, .unmuted, .brighter: self = .happy
        case .agentStarted, .newTrack, .deviceDisconnected, .chargerDisconnected, .breakOver: self = .curious
        case .lowBattery, .criticalBattery, .muted, .dimmer, .volumeDown: self = .worried
        case .musicPaused: self = .idle
        }
    }
}
