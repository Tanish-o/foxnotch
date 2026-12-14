import Foundation

/// One thing the fox can do: walk somewhere, sit, sleep, dance…
///
/// Behaviours are small and independent. Each one moves the fox through its
/// `FoxBody` (setting eased targets, or driving values like position
/// directly) and says when it is done. `FoxPlanner` decides what comes next.
/// To teach the fox something new, write a behaviour and let the planner
/// choose it; nothing else needs to change.
protocol FoxBehaviour: AnyObject {
    /// For logs and debugging.
    var name: String { get }
    /// Frames per second this behaviour needs to look smooth. Calm
    /// behaviours ask for fewer, so the fox costs almost nothing at rest.
    var frameRate: Double { get }

    /// Called once when the behaviour starts.
    func begin(_ fox: FoxBody, world: FoxWorld)
    /// Advances the behaviour by `dt` seconds. `time` counts from `begin`.
    /// Returns true when the behaviour has finished.
    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool
}

extension FoxBehaviour {
    func begin(_ fox: FoxBody, world: FoxWorld) {}
}

/// Frame rates shared by behaviours.
enum FoxFrameRate {
    /// Walking, turning, dancing, hopping.
    static let motion: Double = 30
    /// Standing, sitting, looking around (breathing, blinks, head moves).
    static let calm: Double = 15
    /// Asleep: slow breathing and drifting "z"s.
    static let resting: Double = 6
}

/// Runs behaviours one after another, e.g. "walk there, then sit".
final class FoxSequence: FoxBehaviour {
    let name: String
    private var steps: [FoxBehaviour]
    private var index = 0
    private var stepStart: Double = 0

    init(_ name: String, _ steps: [FoxBehaviour]) {
        self.name = name
        self.steps = steps
    }

    var frameRate: Double { index < steps.count ? steps[index].frameRate : FoxFrameRate.calm }

    func begin(_ fox: FoxBody, world: FoxWorld) {
        index = 0
        stepStart = 0
        steps.first?.begin(fox, world: world)
    }

    func update(_ fox: FoxBody, world: FoxWorld, dt: Double, time: Double) -> Bool {
        guard index < steps.count else { return true }
        if steps[index].update(fox, world: world, dt: dt, time: time - stepStart) {
            index += 1
            stepStart = time
            guard index < steps.count else { return true }
            steps[index].begin(fox, world: world)
        }
        return false
    }
}
