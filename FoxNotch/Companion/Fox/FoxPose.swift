import CoreGraphics
import Foundation

/// Everything the renderer needs to draw one frame of the fox.
///
/// The fox is a small rig: these parameters bend a single, consistent
/// character into every pose (walking, sitting, sleeping, dancing), so all
/// behaviours share one look. Distances are in points, angles in radians.
struct FoxPose: Equatable {
    /// Horizontal position, relative to the notch centre. Positive is right.
    var x: CGFloat = 120
    /// Height above the ground (hops and jumps).
    var lift: CGFloat = 0
    /// 1 = facing right, -1 = facing left. Values in between are mid-turn.
    var facing: CGFloat = -1

    /// 0 = standing, 1 = sitting.
    var sit: CGFloat = 0
    /// 0 = awake, 1 = curled up asleep.
    var sleep: CGFloat = 0

    /// Leg cycle, advanced by walking or running.
    var walkPhase: Double = 0
    /// 0 = legs still, 1 = full stride.
    var walkAmount: CGFloat = 0

    /// Small vertical body motion (breathing, trotting, dancing).
    var bob: CGFloat = 0
    /// Vertical squash and stretch (1 = none).
    var squash: CGFloat = 1
    /// Head tilt; positive tips the nose down.
    var headTilt: CGFloat = 0
    /// Tail raise; positive lifts it.
    var tailLift: CGFloat = 0
    /// Tail swing, added to the raise.
    var tailWag: CGFloat = 0
    /// Ear twitch.
    var earFlick: CGFloat = 0
    /// 1 = eyes open, 0 = closed.
    var eyeOpen: CGFloat = 1
    /// 0…1, happy closed "^ ^" eyes (dancing, excitement).
    var happy: CGFloat = 0
    /// Raised front paw while dancing: -1 far paw, +1 near paw, 0 none.
    var pawRaise: CGFloat = 0
    /// Drives the floating "z z z" while asleep.
    var zzz: Double = 0
    /// 0…1, worried or tired: ears laid back, heavy eyelids (low battery,
    /// mute, dimming).
    var worry: CGFloat = 0
}

/// Pose values behaviours ask for. The brain eases the visible pose
/// towards these, so a change of behaviour never makes the fox jump.
struct FoxTargets {
    var facing: CGFloat = -1
    var sit: CGFloat = 0
    var sleep: CGFloat = 0
    var walkAmount: CGFloat = 0
    var headTilt: CGFloat = 0
    var tailLift: CGFloat = 0
    var happy: CGFloat = 0
    var worry: CGFloat = 0
}

/// The fox's body as behaviours see it: the visible pose (for values a
/// behaviour drives directly, such as position) and the eased targets.
final class FoxBody {
    var pose = FoxPose()
    var targets = FoxTargets()

    /// Turns towards `direction` (+1 right, -1 left). Returns true once the
    /// turn is (nearly) complete.
    @discardableResult
    func face(_ direction: CGFloat) -> Bool {
        targets.facing = direction >= 0 ? 1 : -1
        return abs(pose.facing - targets.facing) < 0.12
    }

    /// Clears the motions that only make sense inside one behaviour.
    func relax() {
        targets.walkAmount = 0
        targets.happy = 0
        targets.headTilt = 0
        targets.tailLift = 0
        targets.worry = 0
        pose.pawRaise = 0
        pose.lift = 0
    }
}
