#if DEBUG
import AppKit
import SwiftUI

/// Renders each island state to a PNG with sample content, for design review
/// and README screenshots. Debug builds only; never part of a release.
/// Run: FoxNotch.app/Contents/MacOS/FoxNotch --render-states <folder>
@MainActor
enum DebugSnapshots {
    /// The appearance `save` renders the island in.
    private static var snapshotScheme = ColorScheme.dark

    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let settings = AppSettings(defaults: UserDefaults(suiteName: "FoxNotchSnapshots") ?? .standard)

        func makeIsland() -> (IslandController, MusicFeature, CalendarFeature) {
            let registry = FeatureRegistry(settings: settings)
            let music = MusicFeature()
            let calendar = CalendarFeature(settings: settings)
            registry.register(music)
            registry.register(calendar)
            let controller = IslandController(registry: registry, settings: settings)
            controller.geometry = NotchGeometry(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                hasNotch: true, notchSize: CGSize(width: 189, height: 33), topOffset: 0, notchMidX: 756
            )
            registry.debugMarkActive(host: controller)
            music.activateForSnapshot(host: controller)
            return (controller, music, calendar)
        }

        let track = NowPlaying(
            sourceID: "com.spotify.client", appName: "Spotify",
            title: "Midnight City", artist: "M83", album: "Hurry Up, We're Dreaming",
            trackID: "sample", isPlaying: true, duration: 243, elapsed: 92, elapsedAt: .now,
            artwork: sampleArtwork()
        )

        // Every island state twice: Dark (the folder itself) and Light
        // (`light/`), as Settings › Appearance would show them.
        for scheme in [ColorScheme.dark, .light] {
            snapshotScheme = scheme
            let out = scheme == .dark ? folder : folder.appending(path: "light")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            // 1. Idle
            do {
                let (controller, _, _) = makeIsland()
                save(controller, settings, "1-idle", out, fox: { pose in pose.x = 140; pose.sit = 1; pose.facing = -1 })
            }
            // 2. Music live activity
            do {
                let (controller, music, _) = makeIsland()
                music.media.debugInject(track)
                save(controller, settings, "2-music-compact", out, fox: { pose in pose.x = -170; pose.facing = 1; pose.happy = 0.8; pose.pawRaise = 1; pose.tailLift = 0.45 })
            }
            // 3. Expanded music
            do {
                let (controller, music, _) = makeIsland()
                music.media.debugInject(track)
                controller.open(feature: .music)
                save(controller, settings, "3-expanded-music", out, fox: { pose in pose.x = 313; pose.sit = 1; pose.facing = -1 })
            }
            // 4. Expanded calendar
            do {
                let (controller, _, calendar) = makeIsland()
                controller.open(feature: .calendar)
                let now = Date()
                calendar.service.debugInject(events: [
                    CalendarEvent(id: "1", title: "Design review", start: now.addingTimeInterval(25 * 60), end: now.addingTimeInterval(85 * 60),
                                  isAllDay: false, calendarTitle: "Work", color: .purple, location: "Studio 2"),
                    CalendarEvent(id: "2", title: "Gym", start: now.addingTimeInterval(4 * 3600), end: now.addingTimeInterval(5 * 3600),
                                  isAllDay: false, calendarTitle: "Personal", color: .green, location: nil),
                    CalendarEvent(id: "3", title: "Dinner with Sam", start: now.addingTimeInterval(26 * 3600), end: now.addingTimeInterval(28 * 3600),
                                  isAllDay: false, calendarTitle: "Personal", color: .orange, location: nil),
                ])
                save(controller, settings, "4-expanded-calendar", out)
            }
            // 5. Calendar permission prompt (the real state on a fresh install)
            do {
                let (controller, _, _) = makeIsland()
                controller.open(feature: .calendar)
                save(controller, settings, "5-calendar-permission", out)
            }
            // 7. System events
            let events: [(String, SystemEvent)] = [
                ("7a-event-volume", SystemEvent(kind: .volume, key: "volume", priority: .level, symbol: "speaker.wave.3.fill", symbolValue: 0.62,
                                                title: "Volume", trailing: "62%", level: 0.62, animation: .none, duration: 2, isTransient: true)),
                ("7b-event-power", SystemEvent(kind: .power, key: "power", priority: .power, symbol: "battery.100percent.bolt",
                                               title: "Power Connected", subtitle: "Charging · 54%", trailing: "54%", tone: .positive, duration: 3)),
                ("7c-event-battery", SystemEvent(kind: .battery, key: "battery", priority: .criticalBattery, symbol: "battery.0percent",
                                                 title: "Low Battery", subtitle: "10% remaining", trailing: "10%", tone: .critical, animation: .none, duration: 6)),
                ("7d-event-bluetooth", SystemEvent(kind: .bluetooth, key: "bt", priority: .connection, symbol: "airpodspro",
                                                   title: "Sam's AirPods Pro", subtitle: "Connected", animation: .none, duration: 3)),
                ("7e-event-wifi", SystemEvent(kind: .wifi, key: "wifi", priority: .connection, symbol: "wifi.slash",
                                              title: "Wi-Fi Disconnected", subtitle: "No Wi-Fi connection", tone: .warning, animation: .none, duration: 3)),
            ]
            for (name, event) in events {
                let (controller, music, _) = makeIsland()
                music.media.debugInject(track)
                controller.enqueueAlert(IslandAlert(duration: 60, contentHeight: SystemEventView.contentHeight,
                                                    content: AnyView(SystemEventView(event: event)), priority: event.priority.rawValue))
                save(controller, settings, name, out, fox: { pose in pose.x = 250; pose.sit = 1; pose.facing = -1 })
            }

            // 8. System Stats, with this Mac's real readings.
            do {
                let registry = FeatureRegistry(settings: settings)
                let stats = SystemStatsFeature(settings: settings)
                registry.register(MusicFeature())
                registry.register(stats)
                let controller = IslandController(registry: registry, settings: settings)
                controller.geometry = NotchGeometry(
                    screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                    hasNotch: true, notchSize: CGSize(width: 189, height: 33), topOffset: 0, notchMidX: 756
                )
                registry.debugMarkActive(host: controller)
                stats.manager.debugTakeReadings(12, every: 0.5)
                controller.open(feature: .systemStats)
                save(controller, settings, "8a-stats-overview", out)
                stats.manager.showsDetails = true
                for section in StatsSection.allCases {
                    stats.manager.section = section
                    save(controller, settings, "8b-stats-\(section.rawValue)", out)
                }
            }

            // 9. Home screen: every starter layout, collapsed items and the
            // editor's preview grid, with this Mac's real readings.
            do {
                LayoutPersistenceManager.debugFolder = FileManager.default.temporaryDirectory.appending(path: "foxnotch-snapshots")
                let registry = FeatureRegistry(settings: settings)
                let home = HomeFeature(sources: HomeSources(
                    music: { HomeMusic(title: track.title, artist: track.artist, appName: track.appName, isPlaying: true, artwork: track.artwork) },
                    musicEnabled: { true },
                    calendar: { .events([
                        // Placeholder events for the design render only (debug builds).
                        HomeCalendarEvent(id: "1", title: "Design review", start: .now.addingTimeInterval(25 * 60), end: .now.addingTimeInterval(85 * 60), isAllDay: false, color: .orange),
                        HomeCalendarEvent(id: "2", title: "Lunch with Sam", start: .now.addingTimeInterval(3 * 3600), end: .now.addingTimeInterval(4 * 3600), isAllDay: false, color: .green),
                        HomeCalendarEvent(id: "3", title: "Gym", start: .now.addingTimeInterval(6 * 3600), end: .now.addingTimeInterval(7 * 3600), isAllDay: false, color: .blue),
                    ]) }
                ))
                registry.register(home)
                let controller = IslandController(registry: registry, settings: settings)
                controller.geometry = NotchGeometry(
                    screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                    hasNotch: true, notchSize: CGSize(width: 189, height: 33), topOffset: 0, notchMidX: 756
                )
                registry.debugMarkActive(host: controller)
                home.data.debugTakeReadings([.cpu, .gpu, .memory, .thermal, .power, .network, .storage], count: 12, every: 0.4)
                for (index, starter) in HomePresets.starters.enumerated() {
                    home.layouts.debugShow(starter.make())
                    controller.open(feature: .home)
                    save(controller, settings, "9\(index)-home-\(starter.name.lowercased().replacingOccurrences(of: " ", with: "-"))", out)
                }
                var styled = HomeLayout(name: "Wide", columns: 8, rows: 3, density: .compact, width: .wide, widgets: [
                    WidgetInstance(kind: .digitalClock, size: .wide), WidgetInstance(kind: .date, size: .small),
                    WidgetInstance(kind: .battery, size: .small), WidgetInstance(kind: .fox, size: .medium),
                    WidgetInstance(kind: .greeting, size: .wide), WidgetInstance(kind: .calendar, size: .wide),
                    WidgetInstance(kind: .cpu, size: .small), WidgetInstance(kind: .memory, size: .small),
                    WidgetInstance(kind: .network, size: .wide), WidgetInstance(kind: .wifi, size: .small),
                    WidgetInstance(kind: .temperature, size: .small), WidgetInstance(kind: .storage, size: .small),
                ])
                styled.theme = ThemeManager.starters[5].theme
                home.layouts.debugShow(styled)
                save(controller, settings, "9x-home-wide-terminal", out)

                var wings = HomePresets.foxnotchDefault()
                wings.collapsedLeading = .time
                wings.collapsedTrailing = .battery
                home.layouts.debugShow(wings)
                home.activate(host: controller)
                controller.collapse()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                save(controller, settings, "9y-home-collapsed", out)

                home.layouts.beginEditing()
                let canvasView = EditableHomeCanvas(layouts: home.layouts, data: home.data,
                                                    selected: .constant(home.layouts.editingLayout.widgets[3].id)) { _ in }
                    .padding(20).background(Theme.surface).environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: canvasView)
                renderer.scale = 2
                if let image = renderer.cgImage {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: out.appendingPathComponent("9z-home-editor-canvas.png"))
                }
                home.layouts.discard()
            }
        }
        snapshotScheme = .dark

        // 6. FOX Companion pose sheet (large, for checking the drawing)
        renderFoxSheet(to: folder.appendingPathComponent("6-fox-poses.png"))
        renderReactions(to: folder, settings: settings, makeIsland: { makeIsland().0 })
        renderSettings(to: folder, settings: settings)
        print("Rendered island states to \(folder.path)")
    }

    /// Measures what the open System Stats dashboard costs: real sampling
    /// and real SwiftUI updates in an off-screen window, details showing
    /// (the most expensive state: top processes and every graph).
    static func benchmarkSystemStats(seconds: TimeInterval = 10) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let settings = AppSettings(defaults: UserDefaults(suiteName: "FoxNotchSnapshots") ?? .standard)
        let feature = SystemStatsFeature(settings: settings)
        feature.manager.showsDetails = true
        // On the real screen (so frames are paced by its refresh rate, as in
        // the island) but behind the desktop, so nothing visible appears.
        let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 680, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
        // Fully transparent, so nothing visible appears, but not occluded.
        window.alphaValue = 0
        window.isOpaque = false
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: SystemStatsDashboard(manager: feature.manager).padding(20).background(.black))
        window.orderFrontRegardless()

        func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        do {
            let sampler = SystemStatsSampler()
            let request = SystemStatsRequest(includeProcesses: true, includeStorage: false, preferredInterface: nil)
            for _ in 0..<3 {
                let start = cpuSeconds()
                _ = sampler.sample(request)
                print(String(format: "One reading (all collectors): %.1f ms CPU", (cpuSeconds() - start) * 1000))
            }
        }
        // Let the first layout settle before measuring.
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        let phases: [(String, Bool, StatsSection)] = [
            ("overview", false, .performance), ("performance details", true, .performance),
            ("power details", true, .power), ("network details", true, .network), ("storage details", true, .storage),
        ]
        for (name, details, section) in phases {
            feature.manager.showsDetails = details
            feature.manager.section = section
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            var perSecond: [String] = []
            let start = cpuSeconds()
            for _ in 0..<Int(seconds) {
                let before = cpuSeconds()
                RunLoop.main.run(until: Date().addingTimeInterval(1))
                perSecond.append(String(format: "%.0f", (cpuSeconds() - before) * 100))
            }
            let used = cpuSeconds() - start
            print(String(format: "System Stats %@ (every %.0f s): %.2f%% of one core over %.0f s. Per second: %@",
                         name, feature.manager.interval, used / seconds * 100, seconds, perSecond.joined(separator: " ")))
        }
        exit(0)
    }

    private static func save(_ controller: IslandController, _ settings: AppSettings, _ name: String, _ folder: URL,
                             fox: ((inout FoxPose) -> Void)? = nil) {
        var companion: FoxCompanion?
        if let fox {
            let c = FoxCompanion(settings: settings) { .init(isPlaying: false, tempoBPM: nil) }
            fox(&c.brain.body.pose)
            c.brain.body.targets.sit = c.brain.body.pose.sit
            c.brain.body.targets.facing = c.brain.body.pose.facing
            c.brain.freezeForSnapshot = true
            companion = c
        }
        let size = IslandController.canvasSize
        let view = ZStack(alignment: .top) {
            // A stand-in desktop: wallpaper, menu bar and the physical notch.
            LinearGradient(colors: [Color(red: 0.16, green: 0.19, blue: 0.3), Color(red: 0.32, green: 0.25, blue: 0.38)],
                           startPoint: .top, endPoint: .bottom)
            Rectangle().fill(.black.opacity(0.25)).frame(height: 33)
            Rectangle().fill(.black).frame(width: 185, height: 32)
            companion?.makeView(island: controller)
            IslandRootView(controller: controller, settings: settings)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, snapshotScheme)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return print("Failed to render \(name)") }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private static func sampleArtwork() -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemPurple, .systemIndigo])?.draw(in: rect, angle: -60)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 110, dy: 110)).fill()
            return true
        }
    }

    private static func renderFoxSheet(to url: URL) {
        func pose(_ edit: (inout FoxPose) -> Void) -> FoxPose {
            var p = FoxPose(); p.x = 0; p.facing = 1; edit(&p); return p
        }
        let poses: [(String, FoxPose)] = [
            ("stand", pose { _ in }),
            ("walk A", pose { $0.walkAmount = 1; $0.walkPhase = .pi / 2; $0.bob = -0.7 }),
            ("walk B", pose { $0.walkAmount = 1; $0.walkPhase = -.pi / 2; $0.bob = -0.7 }),
            ("turning", pose { $0.facing = 0.3; $0.lift = 1.7 }),
            ("sit", pose { $0.sit = 1 }),
            ("look up", pose { $0.headTilt = -0.3; $0.earFlick = 1 }),
            ("sleep", pose { $0.sit = 1; $0.sleep = 1; $0.zzz = 1.2 }),
            ("excited", pose { $0.lift = 7; $0.happy = 1; $0.tailLift = 0.5 }),
            ("dance A", pose { $0.bob = -3; $0.headTilt = 0.24; $0.pawRaise = 1; $0.happy = 0.8; $0.tailLift = 0.45; $0.tailWag = 0.4 }),
            ("dance B", pose { $0.bob = -1; $0.headTilt = -0.24; $0.pawRaise = -1; $0.tailLift = 0.45; $0.tailWag = -0.4 }),
            ("facing left", pose { $0.facing = -1 }),
            ("blink", pose { $0.eyeOpen = 0.1 }),
            ("worried", pose { $0.sit = 1; $0.worry = 0.75; $0.headTilt = 0.25; $0.tailLift = -0.35 }),
            ("alarmed", pose { $0.worry = 1; $0.tailLift = -0.5 }),
        ]
        let cell = CGSize(width: 76, height: 60)
        let view = VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { col in
                        let (name, p) = poses[row * 4 + col]
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(Color(white: 0.16))
                            Rectangle().fill(Color(white: 0.24)).frame(height: 3).offset(y: cell.height - 3)
                            Canvas { gc, size in
                                FoxRenderer.draw(p, in: &gc, origin: CGPoint(x: size.width / 2, y: size.height - 3), scale: 0.8)
                            }
                            Text(name).font(.system(size: 5)).foregroundStyle(.white.opacity(0.6)).padding(2)
                        }
                        .frame(width: cell.width, height: cell.height)
                    }
                }
            }
        }
        let renderer = ImageRenderer(content: view)
        renderer.scale = 5
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }

    /// FOX reactions, mid-animation with their bubbles, beside the island.
    private static func renderReactions(to folder: URL, settings: AppSettings, makeIsland: () -> IslandController) {
        let cases: [(String, FoxReaction, Bool)] = [
            ("f1-greeting", FoxReactionMapper.greeting(now: .now, firstName: "Sam", firstEver: false), false),
            ("f2-low-battery", FoxReactionMapper.reaction(for: .lowBattery(percent: 20), deviceSymbol: nil)!, false),
            ("f3-critical-battery", FoxReactionMapper.reaction(for: .criticalBattery(percent: 5), deviceSymbol: nil)!, true),
            ("f4-charging", FoxReactionMapper.reaction(for: .chargerConnected(percent: 54), deviceSymbol: nil)!, false),
            ("f5-device", FoxReactionMapper.reaction(for: .deviceConnected(name: "Sam’s AirPods Pro"), deviceSymbol: "airpodspro")!, true),
            ("f6-muted", FoxReactionMapper.reaction(for: .muted, deviceSymbol: nil)!, false),
            ("f7-brighter", FoxReaction(kind: .brighter, symbol: "sun.max.fill"), false),
            ("f8-new-track", FoxReaction(kind: .newTrack, message: "Midnight City", symbol: "music.note"), false),
        ]
        for scheme in [ColorScheme.dark, .light] {
        let out = scheme == .dark ? folder : folder.appending(path: "light")
        for (name, reaction, alert) in cases {
            let controller = makeIsland()
            if alert {
                controller.enqueueAlert(IslandAlert(featureID: nil, duration: 5, contentHeight: SystemEventView.contentHeight,
                                                    content: AnyView(SystemEventView(event: SystemEvent(
                                                        kind: .power, key: "x", priority: .power, symbol: "bolt.fill",
                                                        title: reaction.message ?? "", duration: 5))),
                                                    priority: 80, key: "x", isTransient: false, updatesOnly: false))
            }
            let c = FoxCompanion(settings: settings) { .init(isPlaying: false, tempoBPM: nil) }
            let world = c.world(island: controller)
            var now = Date()
            c.brain.body.pose.x = world.besideIsland(side: 1, extra: 4)
            c.brain.react(reaction, now: now)
            for _ in 0..<Int((0.5 + min(reaction.duration * 0.4, 1.2)) * 30) {
                now = now.addingTimeInterval(1.0 / 30)
                _ = c.brain.step(now: now, world: world)
            }
            c.brain.freezeForSnapshot = true
            let size = IslandController.canvasSize
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.16, green: 0.19, blue: 0.3), Color(red: 0.32, green: 0.25, blue: 0.38)],
                               startPoint: .top, endPoint: .bottom)
                Rectangle().fill(.black.opacity(0.25)).frame(height: 33)
                Rectangle().fill(.black).frame(width: 185, height: 32)
                c.makeView(island: controller)
                IslandRootView(controller: controller, settings: settings)
            }
            .frame(width: size.width, height: 120, alignment: .top)
            .clipped()
            .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage else { print("Failed to render \(name)"); continue }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: out.appendingPathComponent("\(name).png"))
        }
        }
    }

    /// The Settings window, a few sections in Light and Dark, drawn from a
    /// real (invisible) window so the sidebar and toolbar are included.
    private static func renderSettings(to folder: URL, settings: AppSettings) {
        let registry = FeatureRegistry(settings: settings)
        registry.register(MusicFeature())
        registry.register(CalendarFeature(settings: settings))
        let context = SettingsContext(settings: settings, registry: registry, updates: .shared, hotKeys: .shared)
        let store = UserDefaults(suiteName: "FoxNotchSnapshots") ?? .standard
        for mode in [AppearanceMode.light, .dark] {
            for pane in [SettingsPane.appearance, .fox, .general, .homeScreen] {
                store.set(pane.rawValue, forKey: "settingsSelectedPane")
                let window = NSWindow()
                let hosting = NSHostingController(rootView: SettingsView(context: context, store: store) { window.title = $0.title })
                hosting.sceneBridgingOptions = [.toolbars]
                window.contentViewController = hosting
                window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
                window.toolbarStyle = .unified
                window.appearance = mode.appearance
                window.setContentSize(NSSize(width: 800, height: 580))
                window.alphaValue = 0
                window.orderFrontRegardless()
                RunLoop.main.run(until: Date().addingTimeInterval(1.2))
                if let frameView = window.contentView?.superview,
                   let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
                    frameView.cacheDisplay(in: frameView.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent("s-\(mode.rawValue)-\(pane.rawValue).png"))
                }
                window.orderOut(nil)
            }
        }
    }
}

#endif
