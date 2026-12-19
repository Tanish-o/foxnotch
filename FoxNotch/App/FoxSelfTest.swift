#if DEBUG
import AppKit
import SwiftUI

/// Automated checks for FOX Companion's position and reactions, and the new
/// settings. Run: FoxNotch.app/Contents/MacOS/FoxNotch --test-fox
/// Uses a scratch UserDefaults suite; never touches the user's settings.
@MainActor
enum FoxSelfTest {
    private static var failures = 0
    private static var passes = 0

    private static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        if condition() {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(name)")
        }
    }

    static func run() -> Never {
        let suite = "foxnotch-fox-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        positioning()
        queue()
        everyReaction()
        moods()
        companion(defaults: defaults)
        greeting(defaults: defaults)
        settingsPersistence(defaults: defaults)
        settingsPanes()
        foxMenu(defaults: defaults)

        defaults.removePersistentDomain(forName: suite)
        print("FOX self-test: \(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    private static func world(_ state: FoxWorld.IslandState = .idle, half: CGFloat = 92, music: Bool = false) -> FoxWorld {
        FoxWorld(island: state, islandHalfWidth: half, canvasHalfWidth: 410, isMusicPlaying: music, tempoBPM: nil)
    }

    /// Steps the brain for `seconds` at 30 fps; returns the poses.
    @discardableResult
    private static func run(_ brain: FoxBrain, from start: inout Date, seconds: Double, world: FoxWorld) -> [FoxPose] {
        var poses: [FoxPose] = []
        let frames = Int(seconds * 30)
        for _ in 0..<frames {
            start = start.addingTimeInterval(1.0 / 30)
            poses.append(brain.step(now: start, world: world))
        }
        return poses
    }

    // MARK: - Always right of the notch

    private static func positioning() {
        let brain = FoxBrain()
        var now = Date()
        var minX = CGFloat.infinity
        var settledClear = true
        let situations: [FoxWorld] = [
            world(.idle), world(.live, half: 150), world(.expanded, half: 300), world(.idle, music: true),
            world(.expanded, half: 350, music: true), world(.live, half: 120, music: true), world(.idle),
        ]
        // ~25 simulated minutes, changing situation every 25 s.
        for round in 0..<60 {
            let w = situations[round % situations.count]
            let poses = run(brain, from: &now, seconds: 25, world: w)
            minX = min(minX, poses.map(\.x).min() ?? 0)
            if let last = poses.last, !w.isClear(last.x), !brain.behaviourName.contains("walk") {
                settledClear = false
                print("  not clear: \(last.x) half \(w.islandHalfWidth) doing \(brain.behaviourName)")
            }
        }
        check(minX > 0, "the fox never goes left of the notch (min x \(minX))")
        check(settledClear, "after settling, the fox is beside the island, never hidden behind it")

        // Starting on the left (an older build's position) it heads right.
        let lost = FoxBrain()
        lost.body.pose.x = -150
        var t = Date()
        let poses = run(lost, from: &t, seconds: 12, world: world())
        check((poses.last?.x ?? -1) > 0, "a fox found on the left walks back to the right")

        let w = world(.expanded, half: 380)
        check(w.besideIsland(side: -1) > 0, "even asked for the left side, the fox's spot is on the right")
        check(w.clamp(-300) == FoxWorld.minimumX, "positions are clamped to the right of the notch")
        check(w.clamp(1000) <= 410 - 26, "positions are clamped inside the fox's canvas")
    }

    // MARK: - Queue

    private static func queue() {
        let q = FoxReactionQueue()
        let t0 = Date()
        let up = FoxReaction(kind: .volumeUp, symbol: "speaker.wave.3.fill")
        check(q.submit(up, now: t0, playing: nil), "a reaction is accepted")
        check(!q.submit(up, now: t0.addingTimeInterval(1), playing: nil), "the same reaction within its cooldown is dropped")
        check(q.take(now: t0.addingTimeInterval(1), playing: nil) == up, "the waiting reaction is taken")
        check(q.take(now: t0.addingTimeInterval(1), playing: nil) == nil, "taken once")
        check(q.submit(up, now: t0.addingTimeInterval(3), playing: nil), "accepted again after its cooldown")
        _ = q.take(now: t0.addingTimeInterval(3), playing: nil)

        let low = FoxReaction(kind: .lowBattery, message: "Battery low · 20%")
        let charger = FoxReaction(kind: .chargerConnected, message: "Charging!")
        let critical = FoxReaction(kind: .criticalBattery, message: "Plug me in! 5%")
        let down = FoxReaction(kind: .volumeDown)
        let t1 = t0.addingTimeInterval(10)
        check(!q.submit(down, now: t1, playing: low), "small reactions are skipped while another plays")
        check(q.submit(charger, now: t1, playing: low), "bigger reactions wait while another plays")
        check(q.take(now: t1, playing: low) == nil, "a waiting reaction doesn't cut a more important one short")
        check(q.submit(critical, now: t1, playing: low), "critical battery is accepted while another plays")
        check(q.take(now: t1, playing: low) == critical, "critical battery interrupts")
        check(q.take(now: t1, playing: critical) == nil, "the lesser waiting reaction was replaced by critical")

        let q2 = FoxReactionQueue()
        q2.submit(charger, now: t0, playing: low)
        check(q2.take(now: t0.addingTimeInterval(FoxReactionQueue.maxWait + 1), playing: nil) == nil, "stale reactions are dropped")

        let q3 = FoxReactionQueue()
        q3.submit(critical, now: t0, playing: nil)
        check(!q3.submit(FoxReaction(kind: .deviceConnected, message: "Hi"), now: t0, playing: nil),
              "a less important reaction doesn't replace a waiting more important one")
        // Flood: holding a volume key.
        let q4 = FoxReactionQueue()
        var accepted = 0
        for i in 0..<20 where q4.submit(up, now: t0.addingTimeInterval(Double(i) * 0.05), playing: nil) { accepted += 1 }
        check(accepted == 1, "holding a key gives one reaction (\(accepted))")
    }

    // MARK: - Every reaction plays and ends

    private static func everyReaction() {
        for kind in FoxReaction.Kind.allCases {
            let brain = FoxBrain()
            var now = Date()
            // Island open: the fox must step aside first.
            let w = world(.expanded, half: 300)
            brain.body.pose.x = 200
            run(brain, from: &now, seconds: 1, world: w)
            let reaction = FoxReaction(kind: kind, message: kind == .volumeUp ? nil : "Test", symbol: "star.fill")
            check(brain.react(reaction, now: now), "\(kind.rawValue): accepted")
            run(brain, from: &now, seconds: 0.1, world: w)
            check(brain.currentReaction == reaction, "\(kind.rawValue): starts at once")
            let poses = run(brain, from: &now, seconds: 0.6, world: w)
            check(brain.bubble?.reaction == reaction, "\(kind.rawValue): shows its bubble")
            let rest = run(brain, from: &now, seconds: reaction.duration + 3, world: w)
            check(brain.currentReaction == nil, "\(kind.rawValue): ends and hands back to normal life")
            let all = poses + rest
            check(all.allSatisfy { $0.x.isFinite && $0.lift.isFinite && $0.squash > 0.5 }, "\(kind.rawValue): sane pose")
            check(all.allSatisfy { $0.x > 0 }, "\(kind.rawValue): stays right of the notch")
            check(w.isClear(all.last?.x ?? 0), "\(kind.rawValue): ends beside the open island")
        }

        // Asleep fox wakes up for a reaction.
        let sleepy = FoxBrain()
        var now = Date()
        sleepy.body.pose.sleep = 1
        sleepy.body.targets.sleep = 1
        sleepy.react(FoxReaction(kind: .chargerConnected, message: "Charging!"), now: now)
        run(sleepy, from: &now, seconds: 3, world: world())
        check(sleepy.body.pose.sleep < 0.2, "a sleeping fox wakes up to react")

        // Critical battery interrupts a playing reaction in the brain.
        let brain = FoxBrain()
        var t = Date()
        brain.react(FoxReaction(kind: .deviceConnected, message: "Hi"), now: t)
        run(brain, from: &t, seconds: 0.3, world: world())
        brain.react(FoxReaction(kind: .criticalBattery, message: "Plug me in!"), now: t)
        run(brain, from: &t, seconds: 0.1, world: world())
        check(brain.currentReaction?.kind == .criticalBattery, "critical battery cuts in straight away")
    }

    // MARK: - Moods, AI agents, idle, personality

    private static func moods() {
        let planner = FoxPlanner()
        var w = world()
        w.isAgentWorking = true
        check(planner.situation(for: w) == .working, "an AI agent working: the fox watches")
        w.isMusicPlaying = true
        check(planner.situation(for: w) == .music, "music still wins over watching")
        w = world()
        w.isMacAway = true
        check(planner.situation(for: w) == .away, "nobody at the Mac: it curls up")
        w.island = .expanded
        check(planner.situation(for: w) == .makeRoom, "the open island always comes first")

        let brain = FoxBrain()
        var now = Date()
        var working = world()
        working.isAgentWorking = true
        run(brain, from: &now, seconds: 4, world: working)
        check(brain.mood == .working && working.isClear(brain.body.pose.x), "watching beside the island, mood working")
        var away = world()
        away.isMacAway = true
        run(brain, from: &now, seconds: 12, world: away)
        check(brain.mood == .sleeping, "away from the Mac: sleeping")
        brain.react(FoxReaction(kind: .agentDone, message: "Done!", tone: .positive), now: now)
        run(brain, from: &now, seconds: 1, world: world())
        check(brain.currentReaction?.kind == .agentDone && brain.mood == .celebrating, "a finished task: celebrating")

        var calm = world()
        calm.intensity = .calm
        run(brain, from: &now, seconds: 0.2, world: calm)
        check(brain.frameInterval >= 1.0 / 20 - 0.0001, "calm intensity draws at most 20 fps")

        var shy = world(); shy.personality = .shy
        var playful = world(); playful.personality = .playful; playful.intensity = .lively
        check(FoxPlanner.RoamOdds(shy).walk < FoxPlanner.RoamOdds(world()).walk
              && FoxPlanner.RoamOdds(world()).walk < FoxPlanner.RoamOdds(playful).walk, "shy wanders least, playful most")
        check(FoxPlanner.RoamOdds(shy).hop == 0 && FoxPlanner.RoamOdds(playful).hop > 0, "only a playful fox hops for joy")
        check(FoxIdleStyle.awake.napDelay == nil && FoxIdleStyle.awake.awayDelay == nil, "Stays awake never naps")
        check(FoxReaction(kind: .agentDone).cooldown >= 60 && FoxReaction(kind: .agentStarted).cooldown >= 60,
              "AI reactions are occasional, not every turn")
    }

    // MARK: - Companion: events, music, settings

    private static func companion(defaults: UserDefaults) {
        let settings = AppSettings(defaults: defaults)
        let fox = FoxCompanion(settings: settings) { FoxCompanion.MusicSignal(isPlaying: false) }
        let t0 = Date()

        func event(_ change: SystemEvent.Change, kind: SystemEventKind = .volume) -> SystemEvent {
            SystemEvent(kind: kind, key: "k", priority: .level, symbol: "headphones", title: "t", duration: 1, change: change)
        }
        func pendingKind() -> FoxReaction.Kind? {
            fox.brain.reactions.take(now: t0, playing: nil)?.kind
        }

        fox.handle(event(.volumeUp), now: t0)
        check(pendingKind() == .volumeUp, "volume up reaches the fox")
        fox.handle(event(.deviceConnected(name: "Sam’s AirPods Pro"), kind: .bluetooth), now: t0)
        let device = fox.brain.reactions.take(now: t0, playing: nil)
        check(device?.message == "Hi, AirPods Pro!" && device?.symbol == "headphones", "devices are greeted by short name with their icon")

        settings.setFoxReaction(.devices, enabled: false)
        fox.handle(event(.deviceDisconnected(name: "Mouse"), kind: .bluetooth), now: t0)
        check(pendingKind() == nil, "a switched-off reaction group is ignored")
        check(!fox.watchedEventKinds.contains(.bluetooth) && fox.watchedEventKinds.contains(.volume), "only enabled groups are watched")
        settings.setFoxReaction(.devices, enabled: true)

        // Brightness: the first reading anchors, small changes are ignored.
        fox.handle(event(.brightness(0.5), kind: .brightness), now: t0)
        check(pendingKind() == nil, "first brightness reading only sets the reference")
        fox.handle(event(.brightness(0.56), kind: .brightness), now: t0)
        check(pendingKind() == nil, "tiny brightness changes are ignored")
        fox.handle(event(.brightness(0.66), kind: .brightness), now: t0)
        check(pendingKind() == .brighter, "a real brightness increase gets a reaction")
        fox.handle(event(.brightness(0.4), kind: .brightness), now: t0.addingTimeInterval(5))
        check(pendingKind() == .dimmer, "a real decrease too")

        // Battery and power.
        fox.handle(event(.criticalBattery(percent: 5), kind: .battery), now: t0)
        check(pendingKind() == .criticalBattery, "critical battery reaches the fox")
        fox.handle(event(.chargerDisconnected(percent: 50), kind: .power), now: t0)
        check(pendingKind() == .chargerDisconnected, "charger unplugged reaches the fox")

        // Music: a new track, a pause; nothing when music reactions are off.
        fox.noticeMusic(.init(isPlaying: true, trackID: "a", title: "Song A"), now: t0)
        fox.noticeMusic(.init(isPlaying: true, trackID: "b", title: "Song B"), now: t0)
        let track = fox.brain.reactions.take(now: t0, playing: nil)
        check(track?.kind == .newTrack && track?.message == "Song B", "a new track gets a reaction with its title")
        fox.noticeMusic(.init(isPlaying: false, trackID: "b", title: "Song B"), now: t0)
        check(pendingKind() == .musicPaused, "pausing gets a reaction")
        fox.noticeMusic(.init(isPlaying: false, trackID: nil), now: t0.addingTimeInterval(10))
        check(pendingKind() == nil, "the player closing is just the end, no reaction")
        settings.setFoxReaction(.media, enabled: false)
        fox.noticeMusic(.init(isPlaying: true, trackID: "c"), now: t0.addingTimeInterval(20))
        fox.noticeMusic(.init(isPlaying: true, trackID: "d"), now: t0.addingTimeInterval(20))
        check(pendingKind() == nil, "music reactions off: no track reaction")
        settings.setFoxReaction(.media, enabled: true)

        settings.foxCompanionEnabled = false
        fox.handle(event(.muted), now: t0.addingTimeInterval(30))
        check(pendingKind() == nil, "fox switched off: no reactions")
        check(fox.watchedEventKinds.isEmpty, "fox switched off: nothing extra is watched")
        settings.foxCompanionEnabled = true

        check(FoxReactionMapper.short("A very long device name here") == "A very long devic…", "long names are shortened")
        var morning = DateComponents()
        morning.year = 2026; morning.month = 12; morning.day = 14; morning.hour = 8
        let date = Calendar.current.date(from: morning)!
        check(FoxReactionMapper.greeting(now: date, firstName: "Sam", firstEver: false).message == "Good morning, Sam!", "morning greeting")
        check(FoxReactionMapper.greeting(now: date, firstName: nil, firstEver: true).message == "Hi! I'm FOX.", "first-ever greeting")
    }

    private static func greeting(defaults: UserDefaults) {
        let settings = AppSettings(defaults: defaults)
        let fox = FoxCompanion(settings: settings) { .init(isPlaying: false) }
        defaults.removeObject(forKey: FoxCompanion.greetedKey)
        fox.greetOnLaunch(delay: 0.05, defaults: defaults)
        fox.greetOnLaunch(delay: 0.05, defaults: defaults)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let first = fox.brain.reactions.take(now: .now, playing: nil)
        check(first?.kind == .greeting, "the fox greets on launch")
        check(first?.message?.hasPrefix("Hi") == true, "the very first greeting introduces the fox")
        check(fox.brain.reactions.take(now: .now, playing: nil) == nil, "only one greeting per launch")
        check(defaults.bool(forKey: FoxCompanion.greetedKey), "remembers it has greeted before")

        settings.foxGreetingEnabled = false
        let quiet = FoxCompanion(settings: settings) { .init(isPlaying: false) }
        quiet.greetOnLaunch(delay: 0.05, defaults: defaults)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(quiet.brain.reactions.take(now: .now, playing: nil) == nil, "no greeting when switched off")
        settings.foxGreetingEnabled = true
    }

    // MARK: - Settings

    private static func settingsPersistence(defaults: UserDefaults) {
        let fresh = UserDefaults(suiteName: "foxnotch-fox-test-fresh-\(UUID().uuidString)")!
        let firstRun = AppSettings(defaults: fresh)
        check(firstRun.appearanceMode == .dark, "appearance defaults to Dark")
        check(firstRun.foxGreetingEnabled, "greeting on by default")
        check(FoxReactionCategory.allCases.allSatisfy { firstRun.isFoxReactionEnabled($0) }, "all reactions on by default")
        check(firstRun.foxCompanionEnabled, "fox on by default")

        let settings = AppSettings(defaults: defaults)
        settings.appearanceMode = .light
        settings.foxGreetingEnabled = false
        settings.setFoxReaction(.brightness, enabled: false)
        settings.glowIntensity = 0.42
        let restarted = AppSettings(defaults: defaults)
        check(restarted.appearanceMode == .light, "appearance survives a restart")
        check(!restarted.foxGreetingEnabled, "greeting setting survives a restart")
        check(!restarted.isFoxReactionEnabled(.brightness) && restarted.isFoxReactionEnabled(.volume), "reaction settings survive a restart")
        check(restarted.glowIntensity == 0.42, "existing settings are untouched")
        check(AppearanceMode.system.appearance == nil, "System follows macOS")
        check(AppearanceMode.light.appearance?.name == .aqua && AppearanceMode.dark.appearance?.name == .darkAqua, "Light and Dark map to AppKit")

        // Theme tokens: the original colours on dark, readable ones on light.
        func rgba(_ color: Color, _ name: NSAppearance.Name) -> [CGFloat] {
            var result: [CGFloat] = []
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let c = NSColor(color).usingColorSpace(.sRGB)!
                result = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
            }
            return result
        }
        func luminance(_ c: [CGFloat]) -> CGFloat {
            func lin(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c[0]) + 0.7152 * lin(c[1]) + 0.0722 * lin(c[2])
        }
        func contrast(_ a: [CGFloat], _ b: [CGFloat]) -> CGFloat {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        check(rgba(Theme.surface, .darkAqua) == [0, 0, 0, 1], "dark island surface is still pure black")
        check(rgba(Theme.primaryText, .darkAqua) == [1, 1, 1, 1], "dark text is still white")
        check(abs(rgba(Theme.secondaryText, .darkAqua)[3] - 0.62) < 0.001, "dark secondary text unchanged")
        check(abs(rgba(Theme.wash(0.06), .darkAqua)[3] - 0.06) < 0.001 && rgba(Theme.wash(0.06), .darkAqua)[0] == 1, "dark washes keep their exact white opacity")
        let lightSurface = rgba(Theme.surface, .aqua)
        check(luminance(lightSurface) > 0.85, "light island surface is light")
        check(contrast(rgba(Theme.primaryText, .aqua), lightSurface) > 12, "light primary text has strong contrast")
        check(contrast(rgba(Theme.purpleLight, .aqua), lightSurface) > 4.5, "light highlight purple is readable on the light surface")
        check(contrast(rgba(Theme.purpleLight, .darkAqua), [0, 0, 0, 1]) > 7, "dark highlight purple is unchanged and readable")
        check([Theme.positive, Theme.warning, Theme.critical].allSatisfy { contrast(rgba($0, .aqua), lightSurface) > 3 },
              "status colours stay readable on the light island")
        check(rgba(Theme.positive, .darkAqua).map { ($0 * 100).rounded() } == [36, 86, 48, 100], "dark status colours unchanged")
    }

    /// FOXNOTCH's right-click menu (it replaces the menu bar icon) and the
    /// fox's right-click area and pause.
    private static func foxMenu(defaults: UserDefaults) {
        final class Recorder: AppCommandHandling {
            var commandState = AppCommandState(version: "1.0.0", isEnabled: true, isFoxShown: true, isFoxPaused: false,
                                               isHomeAvailable: true, isSystemStatsAvailable: false, isHomeEditorAvailable: true)
            var performed: [AppCommand] = []
            func perform(_ command: AppCommand) { performed.append(command) }
        }
        let recorder = Recorder()
        let builder = FoxNotchMenu(commands: recorder)
        let menu = builder.make()
        // AppKit gives a submenu's parent item an action of its own; it is not a command.
        let actionable = menu.items.filter { $0.action != nil && !$0.hasSubmenu }
        let commands = actionable.compactMap { ($0.representedObject as? String).flatMap(AppCommand.init(rawValue:)) }
        check(Set(commands) == Set(AppCommand.allCases) && commands.count == AppCommand.allCases.count,
              "the menu offers every app command exactly once")
        check(actionable.allSatisfy { $0.image != nil }, "every menu command has its symbol")
        check(menu.items.first?.image != nil && menu.items.first?.isEnabled == false, "the menu starts with the logo header")
        let byCommand = Dictionary(actionable.compactMap { item in (item.representedObject as? String).map { ($0, item) } },
                                   uniquingKeysWith: { first, _ in first })
        check(byCommand["systemStats"]?.isEnabled == false && byCommand["home"]?.isEnabled == true,
              "features that are off are greyed out")
        check(byCommand["toggleEnabled"]?.state == .on && byCommand["toggleFox"]?.state == .on, "checkmarks show current state")
        check(byCommand["toggleFoxPaused"]?.title == "Pause FOX Animations", "pause item offers pausing")
        if let quit = byCommand["quit"], let action = quit.action {
            _ = (quit.target as AnyObject).perform(action, with: quit)
        }
        check(recorder.performed == [.quit], "choosing an item performs its command")

        recorder.commandState.isFoxPaused = true
        recorder.commandState.isEnabled = false
        let paused = builder.make()
        check(paused.items.contains { $0.title == "Resume FOX Animations" }, "a paused fox offers resuming")
        check(paused.items.first { $0.title == "Open FOXNOTCH" }?.isEnabled == false
              && paused.items.first { $0.title == "Settings…" }?.isEnabled == true
              && paused.items.first { $0.title == "Quit FOXNOTCH" }?.isEnabled == true,
              "with FOXNOTCH off, island items are greyed but Settings and Quit work")

        // Right-click area follows the fox.
        let rect = FoxCompanion.hitRect(foxX: 500, ground: 33)
        check(rect.contains(CGPoint(x: 500, y: 20)) && rect.contains(CGPoint(x: 480, y: 30)), "the fox's body is right-clickable")
        check(!rect.contains(CGPoint(x: 440, y: 20)) && !rect.contains(CGPoint(x: 500, y: 60)), "the right-click area stays close to the fox")

        let settings = AppSettings(defaults: defaults)
        let fox = FoxCompanion(settings: settings) { FoxCompanion.MusicSignal(isPlaying: false) }
        check(fox.interactionRect() == nil, "no right-click area before the fox is placed")
        settings.foxAnimationsPaused = true
        check(AppSettings(defaults: defaults).foxAnimationsPaused, "pause is remembered")
        check(fox.isShown && !fox.isActive, "a paused fox stays shown but stops reacting")
        fox.handle(SystemEvent(kind: .volume, key: "k", priority: .level, symbol: "speaker", title: "t", duration: 1, change: .volumeUp))
        check(fox.brain.reactions.take(now: .now, playing: nil) == nil, "a paused fox ignores events")
        settings.foxAnimationsPaused = false
        settings.foxCompanionEnabled = false
        check(!fox.isShown && fox.interactionRect() == nil, "a hidden fox has no right-click area")
        settings.foxCompanionEnabled = true
    }

    private static func settingsPanes() {
        let listed = SettingsPane.groups.flatMap { $0 }
        check(Set(listed) == Set(SettingsPane.allCases) && listed.count == SettingsPane.allCases.count,
              "every Settings section is in the sidebar exactly once")
        check(Set(SettingsPane.allCases.map(\.title)).count == SettingsPane.allCases.count, "section titles are unique")
    }
}
#endif
