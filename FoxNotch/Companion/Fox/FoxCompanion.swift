import AppKit
import IOKit.ps
import SwiftUI

/// FOX Companion: a small animated fox living around the notch.
///
/// Pieces:
/// - `FoxBrain` runs the state machine and eases the pose.
/// - `FoxPlanner` chooses behaviours (its personality).
/// - `Behaviours/` holds what it can do (idle, walk, turn, sit, sleep, look
///   around, excited, dance, move aside).
/// - `FoxRenderer` draws the character for a pose.
/// - `FoxWorld` is everything it knows about FOXNOTCH, rebuilt each frame
///   from the island and music state.
@MainActor
final class FoxCompanion: IslandCompanion {
    /// What the fox hears from the music integration: play state, tempo,
    /// and which track (to notice a new one). Nothing else.
    struct MusicSignal: Equatable {
        var isPlaying: Bool
        var tempoBPM: Double?
        var trackID: String? = nil
        var title: String? = nil
    }

    let settings: AppSettings
    let brain = FoxBrain()
    private let music: () -> MusicSignal

    private var lastMusic: MusicSignal?
    /// Brightness level the fox last reacted to (or first saw).
    private var brightnessAnchor: Double?
    private var greeted = false
    private weak var island: IslandController?
    /// On the charger: read once from the power source, then kept up to
    /// date by charger events.
    private var isCharging = FoxCompanion.readCharging()
    /// Seconds since the last keyboard or mouse input, checked on the
    /// shared slow clock (never per frame).
    private var macIdleSeconds: TimeInterval = 0
    private var agentWasWorking = false
    private var agentWasDone = false

    init(settings: AppSettings, music: @escaping () -> MusicSignal) {
        self.settings = settings
        self.music = music
        CoarseClock.shared.schedule("fox.away", every: 20) { [weak self] in self?.checkAway() }
    }

    /// `CGEventSource` reports the session's last input time (public; no
    /// permission, no event monitoring).
    private func checkAway() {
        guard isActive else { return }
        macIdleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                                  eventType: CGEventType(rawValue: ~0)!)
    }

    private static func readCharging() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMACPowerKey
    }

    /// Plays a reaction, without its words when speech bubbles are off (or
    /// a shy fox, except warnings): critical battery always speaks.
    private func say(_ reaction: FoxReaction, now: Date = .now) {
        var reaction = reaction
        let quiet = !settings.foxBubbles || (settings.foxPersonality == .shy && reaction.tone == .normal)
        if quiet, reaction.tone != .critical { reaction.message = nil }
        brain.react(reaction, now: now)
    }

    func makeView(island: IslandController) -> AnyView {
        self.island = island
        return AnyView(FoxCompanionView(companion: self, island: island))
    }

    /// True when the fox is on screen.
    var isShown: Bool { settings.isEnabled && settings.foxCompanionEnabled }
    /// True when the fox is on screen, animating and reacting (not paused
    /// from its menu).
    var isActive: Bool { isShown && !settings.foxAnimationsPaused }

    /// The fox's body as drawn now (pose position, standing height), with a
    /// few points of slack so a moving fox is easy to right-click.
    func interactionRect() -> CGRect? {
        guard isShown, let island else { return nil }
        let ground = island.geometry.topOffset + island.geometry.notchSize.height
        let x = IslandController.canvasSize.width / 2 + brain.body.pose.x
        return Self.hitRect(foxX: x, ground: ground)
    }

    /// The fox is ~60 × 32 units (tail to nose, ears to paws) drawn at
    /// `FoxCompanionView.scale`, centred on its x.
    static func hitRect(foxX: CGFloat, ground: CGFloat) -> CGRect {
        let halfWidth = 30 * FoxCompanionView.scale + 4
        let height = 32 * FoxCompanionView.scale + 4
        return CGRect(x: foxX - halfWidth, y: ground - height, width: halfWidth * 2, height: height + 3)
    }

    /// The system-event kinds the fox needs watched for its enabled
    /// reactions (watched even if their island banners are off).
    var watchedEventKinds: Set<SystemEventKind> {
        guard isActive else { return [] }
        var kinds: Set<SystemEventKind> = []
        for category in FoxReactionCategory.allCases where settings.isFoxReactionEnabled(category) {
            switch category {
            case .battery: kinds.insert(.battery)
            case .power: kinds.insert(.power)
            case .devices: kinds.insert(.bluetooth)
            case .volume: kinds.insert(.volume)
            case .brightness: kinds.insert(.brightness)
            case .media, .focus, .agents: break
            }
        }
        return kinds
    }

    // MARK: - Events

    /// A Mac event from the system-event monitors.
    func handle(_ event: SystemEvent, now: Date = .now) {
        guard isActive, let change = event.change else { return }
        switch change {
        case .chargerConnected, .fullyCharged: isCharging = true
        case .chargerDisconnected: isCharging = false
        default: break
        }
        let category: FoxReactionCategory
        switch change {
        case .lowBattery, .criticalBattery: category = .battery
        case .chargerConnected, .chargerDisconnected, .fullyCharged: category = .power
        case .deviceConnected, .deviceDisconnected: category = .devices
        case .volumeUp, .volumeDown, .muted, .unmuted: category = .volume
        case .brightness: category = .brightness
        }
        guard settings.isFoxReactionEnabled(category) else { return }

        if case .brightness(let level) = change {
            // React only to a real change, not every step of a ramp or a
            // tiny adjustment.
            guard let anchor = brightnessAnchor else {
                brightnessAnchor = level
                return
            }
            let delta = level - anchor
            guard abs(delta) >= FoxReactionMapper.brightnessThreshold else { return }
            brightnessAnchor = level
            say(FoxReaction(kind: delta > 0 ? .brighter : .dimmer,
                                    symbol: delta > 0 ? "sun.max.fill" : "moon.fill"), now: now)
            return
        }
        let deviceSymbol = event.kind == .bluetooth ? event.symbol : nil
        if let reaction = FoxReactionMapper.reaction(for: change, deviceSymbol: deviceSymbol) {
            say(reaction, now: now)
        }
    }

    /// Notices a new track or a pause (music starting and stopping is part
    /// of the planner's dancing).
    func noticeMusic(_ signal: MusicSignal, now: Date = .now) {
        defer { lastMusic = signal }
        guard isActive, settings.isFoxReactionEnabled(.media), let before = lastMusic else { return }
        if signal.isPlaying, before.isPlaying, let id = signal.trackID, let old = before.trackID, id != old {
            let title = signal.title.map { FoxReactionMapper.short($0, limit: 20) }
            say(FoxReaction(kind: .newTrack, message: title, symbol: "music.note"), now: now)
        } else if !signal.isPlaying, before.isPlaying, signal.trackID != nil {
            say(FoxReaction(kind: .musicPaused, symbol: "pause.fill"), now: now)
        }
    }

    /// Moments from the Focus timer (it reaches the fox only through
    /// `AppDelegate`, never its types).
    enum FocusMoment: Equatable {
        case focusFinished(label: String?)
        case breakFinished
        case timerFinished(label: String?)
    }

    /// Whether a focus session is running (set by `AppDelegate`).
    var isFocusing: () -> Bool = { false }

    func noticeFocus(_ moment: FocusMoment, now: Date = .now) {
        guard isActive, settings.isFoxReactionEnabled(.focus) else { return }
        switch moment {
        case .focusFinished(let label):
            say(FoxReaction(kind: .focusDone, message: label.map { FoxReactionMapper.short($0, limit: 18) } ?? "Focus done!",
                                    symbol: "checkmark.seal.fill", tone: .positive), now: now)
        case .breakFinished:
            say(FoxReaction(kind: .breakOver, message: "Break's over", symbol: "brain.head.profile"), now: now)
        case .timerFinished(let label):
            say(FoxReaction(kind: .breakOver, message: label.map { FoxReactionMapper.short($0, limit: 18) } ?? "Time's up",
                                    symbol: "timer"), now: now)
        }
    }

    /// Says hello once per launch (if allowed), a moment after FOXNOTCH
    /// starts. Opening and closing the island never repeats it.
    func greetOnLaunch(delay: TimeInterval = 2.0, defaults: UserDefaults = .standard) {
        guard !greeted else { return }
        greeted = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isActive, self.settings.foxGreetingEnabled else { return }
                let firstEver = !defaults.bool(forKey: Self.greetedKey)
                defaults.set(true, forKey: Self.greetedKey)
                self.say(FoxReactionMapper.greeting(now: .now, firstName: Self.firstName, firstEver: firstEver))
            }
        }
    }

    static let greetedKey = "foxHasGreetedBefore"

    /// The user's first name as macOS knows it, if any.
    static var firstName: String? {
        let full = NSFullUserName()
        guard !full.isEmpty else { return nil }
        let given = PersonNameComponentsFormatter().personNameComponents(from: full)?.givenName
            ?? full.split(separator: " ").first.map(String.init)
        return given.map { FoxReactionMapper.short($0, limit: 14) }
    }

    func world(island: IslandController) -> FoxWorld {
        let state: FoxWorld.IslandState
        switch island.mode {
        case .idle: state = .idle
        case .live: state = .live
        // A system-event banner is wide: step aside and watch it, as when
        // the island is open, so the fox never covers its information.
        case .alert, .expanded: state = .expanded
        }
        let signal = music()
        if signal != lastMusic { noticeMusic(signal) }
        // With music reactions off, the fox doesn't dance either.
        let dances = settings.isFoxReactionEnabled(.media)
        // AI agents, from the island's live activities (never the agents
        // themselves): working while active, done when completed.
        let agents = island.liveActivities.values.filter { $0.indicator == .aiTasks }
        let agentWorking = agents.contains { $0.state == .active }
        let agentDone = agents.contains { $0.state == .completed }
        let agentsWatched = settings.isFoxReactionEnabled(.agents)
        if agentWorking != agentWasWorking || agentDone != agentWasDone {
            noticeAgents(working: agentWorking, done: agentDone)
        }
        return FoxWorld(
            island: state,
            islandHalfWidth: island.layout.size.width / 2,
            canvasHalfWidth: IslandController.canvasSize.width / 2,
            isMusicPlaying: dances && signal.isPlaying,
            tempoBPM: signal.tempoBPM,
            isFocusing: settings.isFoxReactionEnabled(.focus) && isFocusing(),
            isAgentWorking: agentsWatched && agentWorking,
            isCharging: settings.isFoxReactionEnabled(.power) && isCharging,
            isMacAway: settings.foxIdleStyle.awayDelay.map { macIdleSeconds >= $0 } ?? false,
            personality: settings.foxPersonality,
            idleStyle: settings.foxIdleStyle,
            intensity: settings.foxIntensity
        )
    }

    /// Notices an AI agent starting (curious) and finishing (celebrates),
    /// from the AI Agents live activity's own state.
    private func noticeAgents(working: Bool, done: Bool) {
        defer { agentWasWorking = working; agentWasDone = done }
        guard isActive, settings.isFoxReactionEnabled(.agents) else { return }
        if done, !agentWasDone {
            say(FoxReaction(kind: .agentDone, message: "Done!", symbol: "checkmark.circle.fill", tone: .positive))
        } else if working, !agentWasWorking {
            say(FoxReaction(kind: .agentStarted, symbol: "sparkles"))
        }
    }
}

/// Hosts the fox. It lives in its own hosting view behind the island, and
/// each frame only redraws one fixed-size canvas: no layout, nothing else in
/// the island is touched. The timeline runs only while the fox is shown;
/// when FOX Companion or FOXNOTCH is switched off the view is empty and
/// nothing ticks.
struct FoxCompanionView: View {
    let companion: FoxCompanion
    let island: IslandController

    /// 0.8 makes the fox ~24 pt tall standing, so it fits the menu bar.
    static let scale: CGFloat = 0.8

    var body: some View {
        let settings = companion.settings
        let canvas = IslandController.canvasSize
        // The fox stands on the bottom edge of the menu bar band, level with
        // the bottom of the notch (or of the floating island's top row).
        let ground = island.geometry.topOffset + island.geometry.notchSize.height
        let height = ground + 8

        let energy = EnergyMonitor.shared

        Group {
            if companion.isShown, settings.foxAnimationsPaused || !energy.animationsRunning {
                // Paused from its menu, or nobody can see it (displays
                // asleep, screen saver, Mac locked): one still frame, no
                // timeline; it resumes from the same pose.
                let pose = companion.brain.body.pose
                Canvas { gc, size in
                    FoxRenderer.draw(pose, in: &gc, origin: CGPoint(x: size.width / 2 + pose.x, y: ground), scale: Self.scale)
                }
            } else if companion.isShown {
                TimelineView(FoxTimelineSchedule(brain: companion.brain, slowdown: energy.isSaving ? 2 : 1)) { context in
                    let world = companion.world(island: island)
                    let pose = companion.brain.step(now: context.date, world: world)
                    let bubble = companion.brain.bubble
                    Canvas { gc, size in
                        FoxRenderer.draw(
                            pose, in: &gc,
                            origin: CGPoint(x: size.width / 2 + pose.x, y: ground),
                            scale: Self.scale
                        )
                        if let bubble {
                            FoxBubble.draw(bubble.reaction, age: bubble.age, in: &gc, canvas: size,
                                           foxX: pose.x, ground: ground, world: world)
                        }
                    }
                }
            }
        }
        .frame(width: canvas.width, height: height)
        .frame(width: canvas.width, height: canvas.height, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The fox's speech bubble: a small dark capsule beside it with a symbol
/// and a few words, fading in and out. It goes on the side away from the
/// island, never over it, and shows just the symbol if there's no room.
enum FoxBubble {
    static let fadeIn: TimeInterval = 0.18
    static let fadeOut: TimeInterval = 0.35

    /// How long the bubble stays: the reaction, at least long enough to
    /// read a message.
    static func lifetime(_ reaction: FoxReaction) -> TimeInterval {
        reaction.message == nil ? min(reaction.duration, 1.2) : max(reaction.duration, 2.4)
    }

    static func color(_ tone: FoxReaction.Tone) -> Color {
        switch tone {
        case .normal: Theme.purpleLight
        case .positive: Color(light: NSColor(srgbRed: 0.10, green: 0.58, blue: 0.27, alpha: 1), dark: NSColor(srgbRed: 0.35, green: 0.85, blue: 0.45, alpha: 1))
        case .warning: Color(light: NSColor(srgbRed: 0.78, green: 0.45, blue: 0.0, alpha: 1), dark: NSColor(srgbRed: 1, green: 0.72, blue: 0.2, alpha: 1))
        case .critical: Color(light: NSColor(srgbRed: 0.84, green: 0.16, blue: 0.16, alpha: 1), dark: NSColor(srgbRed: 1, green: 0.32, blue: 0.3, alpha: 1))
        }
    }

    static func draw(_ reaction: FoxReaction, age: TimeInterval, in gc: inout GraphicsContext,
                     canvas: CGSize, foxX: CGFloat, ground: CGFloat, world: FoxWorld) {
        let life = lifetime(reaction)
        guard age >= 0, age < life else { return }
        let alpha = min(1, age / fadeIn, (life - age) / fadeOut)

        let tint = color(reaction.tone)
        var text = Text("")
        if let symbol = reaction.symbol {
            text = text + Text(Image(systemName: symbol)).foregroundColor(tint)
        }
        var full = text
        if let message = reaction.message {
            full = text + Text((reaction.symbol == nil ? "" : " ") + message).foregroundColor(Theme.primaryText)
        }
        let font = Font.system(size: 10, weight: .semibold, design: .rounded)

        // Right of the fox if there's room, else left of it (still clear of
        // the island), else just the symbol.
        let foxRight = foxX + 13
        let foxLeft = foxX - 13
        let maxRight = canvas.width / 2 - 4
        let minLeft = world.islandHalfWidth + 6
        func fits(_ resolved: GraphicsContext.ResolvedText) -> (CGFloat, CGSize)? {
            let size = resolved.measure(in: CGSize(width: 400, height: 20))
            let width = size.width + 12
            if foxRight + width <= maxRight { return (foxRight, size) }
            if foxLeft - width >= minLeft { return (foxLeft - width, size) }
            return nil
        }
        var resolved = gc.resolve(full.font(font))
        var placement = fits(resolved)
        if placement == nil, reaction.message != nil {
            resolved = gc.resolve(text.font(font))
            placement = fits(resolved)
        }
        guard let (left, size) = placement else { return }

        var layer = gc
        layer.opacity = alpha
        let rect = CGRect(x: canvas.width / 2 + left, y: ground - 22, width: size.width + 12, height: 16)
        let capsule = Capsule().path(in: rect)
        layer.fill(capsule, with: .color(Theme.surface.opacity(0.85)))
        layer.stroke(capsule, with: .color(tint.opacity(0.55)), lineWidth: 0.8)
        layer.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
    }
}

