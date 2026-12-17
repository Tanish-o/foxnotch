import AppKit

/// Turns two-finger trackpad scrolling over the open island into view
/// navigation, without getting in the way of ordinary scrolling.
///
/// - Only trackpad gestures with phases count (a mouse wheel never
///   navigates).
/// - The gesture's axis is decided once, after a few points of movement:
///   mostly vertical gestures are left alone for the whole gesture, so
///   lists and dashboards scroll as before.
/// - A gesture over content that scrolls horizontally (agent cards, match
///   chips, transfers) belongs to that content while it can still scroll
///   that way. At its end, the gesture switches view, as in Safari; so a
///   row that fills the whole view never traps the user there.
/// - Until the axis is decided, events are held back, not delivered: a
///   scroll view that saw a gesture start but never end stays stuck partway.
/// - A horizontal gesture switches view once it passes `threshold`, at most
///   once per gesture; its momentum afterwards is swallowed.
/// - The direction follows the content, like swiping between pages in
///   Safari: content moving left (with natural scrolling, fingers moving
///   left) shows the next view.
struct IslandSwipeTracker {
    enum Axis: Equatable { case undecided, horizontal, vertical, passthrough }

    enum Output: Equatable {
        /// Not ours: deliver the event as usual, after any held ones.
        case pass
        /// Not decided yet: keep the event until `pass`; any other output
        /// means the held events are dropped.
        case hold
        /// Ours: swallow it and show this much lean (-1...1).
        case consume(progress: CGFloat)
        /// Ours: switch view (+1 next, -1 previous) and swallow it.
        case navigate(step: Int)
    }

    /// How far the content under the pointer can still scroll sideways.
    struct ScrollRoom: Equatable {
        /// More content past the left edge (content can move right).
        var left = false
        /// More content past the right edge (content can move left).
        var right = false
        static let none = ScrollRoom()
    }

    /// Movement before the axis is decided.
    static let lockDistance: CGFloat = 10
    /// Horizontal movement must be this many times the vertical to count.
    static let horizontalBias: CGFloat = 1.5
    /// Horizontal distance (points of scrolling) that switches view.
    static let threshold: CGFloat = 70

    private(set) var axis: Axis = .undecided
    private var room = ScrollRoom.none
    private(set) var dx: CGFloat = 0
    private(set) var dy: CGFloat = 0
    private(set) var hasNavigated = false
    /// Momentum after a gesture this tracker took is swallowed too.
    private(set) var swallowsMomentum = false

    /// A new gesture starts (fingers down).
    mutating func begin(room: ScrollRoom = .none) {
        self.room = room
        axis = .undecided
        dx = 0
        dy = 0
        hasNavigated = false
        swallowsMomentum = false
    }

    /// Fingers moved. Deltas are the event's `scrollingDeltaX/Y`.
    mutating func change(deltaX: CGFloat, deltaY: CGFloat) -> Output {
        switch axis {
        case .passthrough, .vertical:
            return .pass
        case .undecided:
            dx += deltaX
            dy += deltaY
            guard hypot(dx, dy) >= Self.lockDistance else { return .hold }
            if abs(dx) < abs(dy) * Self.horizontalBias {
                axis = .vertical
            } else {
                axis = (dx < 0 ? room.right : room.left) ? .passthrough : .horizontal
            }
            return axis == .horizontal ? horizontalOutput() : .pass
        case .horizontal:
            dx += deltaX
            dy += deltaY
            return horizontalOutput()
        }
    }

    /// Fingers lifted (or the gesture was cancelled).
    mutating func end() -> Output {
        let wasOurs = axis == .horizontal
        swallowsMomentum = wasOurs
        axis = .undecided
        dx = 0
        dy = 0
        return wasOurs ? .consume(progress: 0) : .pass
    }

    /// A momentum event after the fingers lifted.
    mutating func momentum(ended: Bool) -> Output {
        let swallow = swallowsMomentum
        if ended { swallowsMomentum = false }
        return swallow ? .consume(progress: 0) : .pass
    }

    private mutating func horizontalOutput() -> Output {
        if !hasNavigated, abs(dx) >= Self.threshold {
            hasNavigated = true
            return .navigate(step: dx < 0 ? 1 : -1)
        }
        // After switching, the rest of the gesture is swallowed without lean.
        guard !hasNavigated else { return .consume(progress: 0) }
        return .consume(progress: max(-1, min(1, dx / Self.threshold)))
    }
}

/// Keys the open island answers to once it has keyboard focus. Only keys
/// nothing inside the island used reach it (a text field or a control that
/// takes arrow keys keeps them), and never with ⌘, ⌥, ⌃ or ⇧ held.
enum IslandKeyCommand: Equatable {
    case previousView, nextView, close

    static func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> IslandKeyCommand? {
        guard modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return nil }
        switch keyCode {
        case 123: return .previousView   // ←
        case 124: return .nextView       // →
        case 53: return .close           // Escape
        default: return nil
        }
    }
}
