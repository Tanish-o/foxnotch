#if DEBUG
import AppKit
import SwiftUI

/// Automated checks for the Default Home View and Settings › Notifications.
/// Run: FoxNotch.app/Contents/MacOS/FoxNotch --test-island
/// Uses scratch UserDefaults suites; never touches the user's settings.
@MainActor
enum IslandSelfTest {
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
        persistence()
        migration()
        filter()
        defaultView()
        returnToMainScreen()
        indicators()
        systemEvents()
        activityAlerts()
        settingsPanes()
        navigation()
        swipeTracker()
        keyCommands()
        onboarding()
        navigationHint()
        smartActivityStack()
        energy()
        focus()
        viewOrder()
        reactiveIsland()
        print("Island self-test: \(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// A scratch settings store, removed at the end of `body`.
    private static func withSettings(_ body: (AppSettings, UserDefaults) -> Void) {
        let suite = "foxnotch-island-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        body(AppSettings(defaults: defaults), defaults)
        defaults.removePersistentDomain(forName: suite)
    }

    private static let home = FeatureID("test-home")
    private static let music = FeatureID("test-music")
    private static let stats = FeatureID("test-stats")
    private static let off = FeatureID("test-off")

    /// A registry with a home screen and three features (one switched off),
    /// all marked running, and an island controller on it.
    private static func island(_ settings: AppSettings) -> (IslandController, FeatureRegistry) {
        let registry = FeatureRegistry(settings: settings)
        registry.register(TestFeature(id: home, isHome: true))
        registry.register(TestFeature(id: music))
        registry.register(TestFeature(id: stats))
        registry.register(TestFeature(id: off))
        settings.setFeature(off, enabled: false)
        let controller = IslandController(registry: registry, settings: settings)
        registry.debugMarkActive(host: controller)
        return (controller, registry)
    }

    private static func live(_ indicator: IslandIndicator? = nil, ambient: Bool = false) -> LiveActivity {
        LiveActivity(priority: 10, leadingWidth: 40, trailingWidth: 40, leading: AnyView(EmptyView()),
                     trailing: AnyView(EmptyView()), isAmbient: ambient, indicator: indicator)
    }

    private static func alert(_ notice: IslandNotice?, key: String = "k", signature: String? = "s",
                              critical: Bool = false, feature: FeatureID? = nil) -> IslandAlert {
        IslandAlert(featureID: feature, duration: 60, contentHeight: 40, content: AnyView(EmptyView()),
                    key: key, notice: notice, isCritical: critical, signature: signature)
    }

    // MARK: - Settings

    private static func persistence() {
        withSettings { settings, defaults in
            check(settings.startView == .activeActivity, "default view starts as Active Activity (unchanged behaviour)")
            check(IslandNotice.allCases.allSatisfy { settings.isNoticeEnabled($0) }, "every banner is on by default")
            check(IslandIndicator.allCases.allSatisfy { settings.isIndicatorEnabled($0) }, "every indicator is on by default")
            check(!settings.onlyCriticalNotices && settings.showDeviceDisconnects && settings.deviceRepeatInterval == .fiveMinutes,
                  "device defaults")

            settings.startView = .feature(FeatureID("systemStats"))
            settings.setNotice(.phones, enabled: false)
            settings.setNotice(.wifi, enabled: false)
            settings.setIndicator(.music, enabled: false)
            settings.onlyCriticalNotices = true
            settings.setDevice(id: "aa-bb", name: "Headphones", muted: true)
            settings.showDeviceDisconnects = false
            settings.deviceRepeatInterval = .oneHour

            let reloaded = AppSettings(defaults: defaults)
            check(reloaded.startView == .feature(FeatureID("systemStats")), "default view survives a restart")
            check(!reloaded.isNoticeEnabled(.phones) && !reloaded.isNoticeEnabled(.wifi) && reloaded.isNoticeEnabled(.bluetooth),
                  "banner switches survive a restart")
            check(!reloaded.isIndicatorEnabled(.music) && reloaded.isIndicatorEnabled(.downloads), "indicator switches survive a restart")
            check(reloaded.onlyCriticalNotices, "only-critical survives a restart")
            check(reloaded.isDeviceMuted(id: "aa-bb") && reloaded.mutedDevices["aa-bb"] == "Headphones", "muted device survives a restart")
            check(!reloaded.showDeviceDisconnects && reloaded.deviceRepeatInterval == .oneHour, "device options survive a restart")

            reloaded.setDevice(id: "aa-bb", name: "Headphones", muted: false)
            check(!AppSettings(defaults: defaults).isDeviceMuted(id: "aa-bb"), "unmuting is remembered")

            // The activity switches in Settings › Activities are the same switches.
            reloaded.aiTaskPopups = false
            check(!reloaded.isNoticeEnabled(.aiTasks), "Activities' task popup switch is the AI tasks banner switch")
            reloaded.setNotice(.sports, enabled: false)
            check(!reloaded.sportsHighlights, "the sports banner switch is Activities' highlights switch")
            reloaded.aiUsageAlerts = false
            check(!AppSettings(defaults: defaults).isNoticeEnabled(.aiLimits), "AI limit switch persists")

            // Volume/brightness monitors follow their switches (key takeover);
            // the others always run so their banners can be hidden, not stopped.
            reloaded.setNotice(.volume, enabled: false)
            reloaded.setNotice(.bluetooth, enabled: false)
            reloaded.setNotice(.battery, enabled: false)
            check(!reloaded.isSystemEventEnabled(.volume), "volume switch off stops the volume key takeover")
            check(reloaded.isSystemEventEnabled(.bluetooth) && reloaded.isSystemEventEnabled(.battery) && reloaded.isSystemEventEnabled(.wifi),
                  "connection and battery monitoring keep running with their banners off")
        }
    }

    private static func migration() {
        withSettings { _, defaults in
            // `withSettings` already opened this store, which marks it as
            // migrated; an earlier version's store has no such mark.
            defaults.removeObject(forKey: "noticesMigratedFromSystemEvents")
            defaults.set(["bluetooth", "wifi"], forKey: "disabledSystemEvents")
            defaults.set(false, forKey: "aiTaskPopups")
            defaults.set(true, forKey: "sportsHighlights")
            let settings = AppSettings(defaults: defaults)
            check(!settings.isNoticeEnabled(.bluetooth) && !settings.isNoticeEnabled(.phones), "old Bluetooth switch carries over to both device kinds")
            check(!settings.isNoticeEnabled(.wifi), "old Wi-Fi switch carries over")
            check(settings.isNoticeEnabled(.power) && settings.isNoticeEnabled(.battery) && settings.isNoticeEnabled(.volume),
                  "kinds that were on stay on")
            check(!settings.isNoticeEnabled(.aiTasks) && settings.isNoticeEnabled(.sports) && settings.isNoticeEnabled(.aiLimits),
                  "old activity switches carry over")
            settings.setNotice(.wifi, enabled: true)
            check(AppSettings(defaults: defaults).isNoticeEnabled(.wifi), "migration runs only once")
        }
    }

    // MARK: - Filter

    private static func filter() {
        withSettings { settings, _ in
            let filter = IslandNoticeFilter()
            let now = Date()
            check(filter.admit(alert(.wifi, key: "w", signature: "Connected"), settings: settings, now: now), "a banner that's on shows")
            check(!filter.admit(alert(.wifi, key: "w", signature: "Connected"), settings: settings, now: now.addingTimeInterval(2)),
                  "an exact duplicate is dropped")
            check(!filter.admit(alert(.wifi, key: "w", signature: "Connected"), settings: settings, now: now.addingTimeInterval(600)),
                  "the same state again within 30 minutes is dropped")
            check(filter.admit(alert(.wifi, key: "w", signature: "Disconnected"), settings: settings, now: now.addingTimeInterval(601)),
                  "a changed state shows")
            check(filter.admit(alert(.wifi, key: "w", signature: "Connected"), settings: settings, now: now.addingTimeInterval(602)),
                  "and changing back shows too")
            check(filter.admit(alert(.wifi, key: "w2", signature: "Connected"), settings: settings, now: now),
                  "the same text for something else shows")

            settings.setNotice(.wifi, enabled: false)
            check(!filter.admit(alert(.wifi, key: "x", signature: "a"), settings: settings, now: now), "a switched-off kind is hidden")
            check(filter.admit(alert(.power, key: "x", signature: "a"), settings: settings, now: now), "other kinds still show")

            settings.setNotice(.battery, enabled: false)
            settings.onlyCriticalNotices = true
            check(filter.admit(alert(.battery, key: "b", signature: "5%", critical: true), settings: settings, now: now),
                  "a critical alert shows with its kind off and only-critical on")
            check(!filter.admit(alert(.battery, key: "b", signature: "5%", critical: true), settings: settings, now: now.addingTimeInterval(3)),
                  "an exact duplicate critical alert is dropped")
            check(filter.admit(alert(.battery, key: "b", signature: "5%", critical: true), settings: settings, now: now.addingTimeInterval(20)),
                  "a critical alert repeats after the short duplicate window")
            check(!filter.admit(alert(.power, key: "p", signature: "a"), settings: settings, now: now), "only-critical hides other banners")
            var volume = alert(.volume, key: "v", signature: nil)
            volume.isTransient = true
            check(filter.admit(volume, settings: settings, now: now), "volume feedback still shows with only-critical on")
            check(filter.admit(volume, settings: settings, now: now), "volume updates are never duplicates")
            check(filter.admit(alert(nil, key: "n"), settings: settings, now: now), "alerts without a kind are unaffected")
        }
    }

    // MARK: - Default Home View

    private static func defaultView() {
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            controller.handleTap()
            check(controller.selectedFeature == home, "Active Activity with nothing going on opens Home")
            controller.collapse()
            controller.setLiveActivity(live(.music), for: music)
            controller.handleTap()
            check(controller.selectedFeature == music, "Active Activity opens what's going on")
            controller.collapse()

            settings.startView = .feature(stats)
            controller.handleTap()
            check(controller.selectedFeature == stats, "a chosen view opens even while something else is going on")
            check(controller.isOpen, "the island is open")
            controller.select(music)
            check(controller.selectedFeature == music, "other views stay reachable from the open island")
            controller.collapse()

            settings.startView = .feature(home)
            controller.toggle()
            check(controller.selectedFeature == home, "changing the setting takes effect at the next opening, no restart")
            controller.collapse()

            settings.startView = .feature(off)
            controller.handleTap()
            check(controller.selectedFeature == home, "a switched-off view falls back to Home")
            controller.collapse()

            settings.startView = .feature(FeatureID("no-such-feature"))
            controller.handleTap()
            check(controller.selectedFeature == home, "a view that doesn't exist falls back to Home")
            controller.collapse()

            settings.setFeature(home, enabled: false)
            settings.startView = .feature(off)
            controller.handleTap()
            check(controller.selectedFeature != nil && controller.selectedFeature != off,
                  "with Home off too, the island still opens on something")
            controller.collapse()
            settings.setFeature(home, enabled: true)

            // A banner that belongs to a feature still opens that feature.
            settings.startView = .feature(stats)
            controller.enqueueAlert(alert(nil, key: "m", signature: nil, feature: music))
            controller.handleTap()
            check(controller.selectedFeature == music, "clicking a feature's banner opens that feature")
            controller.collapse()

            // A shortcut for a specific feature isn't overridden.
            controller.toggle(feature: home)
            check(controller.selectedFeature == home, "opening a specific feature ignores the default view")
            controller.collapse()
            controller.reset()
        }
    }

    private static func returnToMainScreen() {
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            settings.startView = .feature(stats)
            controller.setLiveActivity(live(.music), for: music)
            controller.handleTap()
            controller.select(music)
            controller.setLiveActivity(nil, for: music)
            check(controller.selectedFeature == stats, "when the activity being viewed ends, the island returns to the default view")
            controller.collapse()

            settings.startView = .feature(music)
            controller.setLiveActivity(live(.music), for: music)
            controller.handleTap()
            check(controller.selectedFeature == music, "opens on Music")
            controller.setLiveActivity(nil, for: music)
            check(controller.selectedFeature == music, "Music stays when it is the default view and playback stops")
            controller.collapse()

            settings.startView = .activeActivity
            controller.setLiveActivity(live(.music), for: music)
            controller.handleTap()
            controller.setLiveActivity(nil, for: music)
            check(controller.selectedFeature == home, "with Active Activity, the end of the last activity brings back Home")
            controller.collapse()

            // Home's own items changing doesn't move the island away from Home.
            settings.startView = .feature(stats)
            controller.setLiveActivity(live(ambient: true), for: home)
            controller.toggle(feature: home)
            controller.setLiveActivity(nil, for: home)
            check(controller.selectedFeature == home, "Home's items changing doesn't leave Home")
            controller.reset()
        }
    }

    // MARK: - Around the notch

    private static func indicators() {
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            controller.setLiveActivity(live(.music), for: music)
            check(controller.mode == .live(music), "Now Playing shows around the notch")
            settings.setIndicator(.music, enabled: false)
            check(controller.mode == .idle, "switched off, the notch stays clear, right away")
            check(controller.liveActivities[music] != nil, "the activity itself keeps running")
            check(controller.activeActivities.contains { $0.id == music }, "and is still in the open island's activity selector")
            controller.setLiveActivity(live(.downloads), for: stats)
            check(controller.mode == .live(stats), "other indicators still show")
            controller.handleTap()
            check(controller.selectedFeature == stats, "Active Activity opens the activity that's shown")
            controller.collapse()
            settings.setIndicator(.music, enabled: true)
            check(controller.topLiveActivity != nil, "switched back on, it shows again")
            settings.setIndicator(.downloads, enabled: false)
            settings.setIndicator(.music, enabled: false)
            check(controller.mode == .idle, "with every indicator off the notch stays clear")
            controller.setLiveActivity(live(), for: home)
            check(controller.mode == .live(home), "items without a switch (Home's) are unaffected")
            controller.reset()
        }
    }

    // MARK: - System events

    private static func device(_ name: String, phone: Bool, id: String? = nil) -> SystemEventDevice {
        SystemEventDevice(id: id ?? name, name: name, isPhoneOrComputer: phone)
    }

    private static func deviceEvent(_ device: SystemEventDevice, connected: Bool = true) -> SystemEvent {
        SystemEvent(kind: .bluetooth, key: "bluetooth.\(device.id)", priority: .connection, symbol: "iphone",
                    title: device.name, subtitle: connected ? "Connected" : "Disconnected", duration: 2.6,
                    change: connected ? .deviceConnected(name: device.name) : .deviceDisconnected(name: device.name),
                    device: device)
    }

    private static func batteryEvent(percent: Int) -> SystemEvent {
        let critical = percent <= 10
        return SystemEvent(kind: .battery, key: "battery", priority: critical ? .criticalBattery : .lowBattery,
                           symbol: "battery.0percent", title: critical ? "Battery Critically Low" : "Low Battery",
                           subtitle: "\(percent)% remaining", duration: 4,
                           change: critical ? .criticalBattery(percent: percent) : .lowBattery(percent: percent))
    }

    private static func systemEvents() {
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            let manager = SystemEventManager(settings: settings, host: controller)
            var heard: [String] = []
            manager.onEvent = { heard.append($0.title) }
            let now = Date()
            @MainActor func shown(_ event: SystemEvent, at offset: TimeInterval = 0) -> Bool {
                controller.reset()
                manager.post(event, now: now.addingTimeInterval(offset))
                return controller.currentAlert != nil
            }

            let iPhone = device("iPhone", phone: true)
            let headphones = device("Headphones", phone: false)
            check(SystemEvent(kind: .bluetooth, key: "k", priority: .connection, symbol: "s", title: "t", duration: 1, device: iPhone).notice == .phones,
                  "a phone's event is an iPhone/iPad/Mac banner")
            check(deviceEvent(headphones).notice == .bluetooth, "an accessory's event is a Bluetooth banner")
            check(BluetoothMonitor.isPhoneOrComputer(classMajor: 0x02, name: "Phone") && BluetoothMonitor.isPhoneOrComputer(classMajor: 0, name: "My iPad")
                  && !BluetoothMonitor.isPhoneOrComputer(classMajor: 0x04, name: "AirPods Pro"), "phones, iPads and Macs are recognised")

            check(shown(deviceEvent(iPhone)), "the phone's banner shows by default")
            settings.setNotice(.phones, enabled: false)
            heard.removeAll()
            check(!shown(deviceEvent(iPhone), at: 1000), "phone connection banners can be switched off")
            check(heard == ["iPhone"], "the phone is still monitored (the fox still hears it)")
            check(shown(deviceEvent(headphones), at: 1000), "accessory banners still show with phones off")

            settings.setDevice(id: headphones.id, name: headphones.name, muted: true)
            heard.removeAll()
            check(!shown(deviceEvent(headphones), at: 2000), "a muted device shows no banner")
            check(heard.isEmpty, "a muted device doesn't make the fox greet it either")
            settings.setDevice(id: headphones.id, name: headphones.name, muted: false)

            let mouse = device("Mouse", phone: false)
            check(shown(deviceEvent(mouse), at: 3000), "a device's first connection shows")
            check(!shown(deviceEvent(mouse), at: 3060), "the same device connecting again within 5 minutes doesn't")
            check(shown(deviceEvent(mouse), at: 3400), "after 5 minutes it shows again")
            check(shown(deviceEvent(mouse, connected: false), at: 3401), "disconnections show by default")
            settings.showDeviceDisconnects = false
            check(!shown(deviceEvent(mouse, connected: false), at: 9000), "disconnections can be switched off")
            settings.deviceRepeatInterval = .always
            check(shown(deviceEvent(mouse), at: 9100) && shown(deviceEvent(mouse), at: 9120), "'Every time' shows each connection")
            check(!shown(deviceEvent(mouse), at: 9122), "but not an exact duplicate seconds later")

            // Battery: critical alerts are kept.
            settings.setNotice(.battery, enabled: false)
            settings.onlyCriticalNotices = true
            check(!shown(batteryEvent(percent: 20)), "the 20% warning follows its switch")
            check(shown(batteryEvent(percent: 10)), "critically low battery always shows")
            check(shown(batteryEvent(percent: 5), at: 30), "and so does 5%")
            check(!shown(deviceEvent(mouse), at: 20000), "only-critical hides device banners")
            settings.onlyCriticalNotices = false
            settings.setNotice(.battery, enabled: true)
            check(shown(batteryEvent(percent: 20), at: 40), "the 20% warning shows when on")

            let volume = SystemEvent(kind: .volume, key: "volume", priority: .level, symbol: "speaker", title: "Volume",
                                     duration: 1.5, isTransient: true, change: .volumeUp)
            settings.onlyCriticalNotices = true
            check(shown(volume), "volume feedback shows with only-critical on")
            settings.onlyCriticalNotices = false
            settings.setNotice(.volume, enabled: false)
            check(!shown(volume), "volume banners can be switched off")
            controller.reset()
        }
    }

    // MARK: - Activities

    private static func activityAlerts() {
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            let activities = ActivityManager()
            activities.attach(host: controller)
            @MainActor func shown(_ title: String, _ notice: IslandNotice, critical: Bool = false) -> Bool {
                controller.reset()
                activities.flash(ActivityHighlight(feature: music, key: title, priority: 50, symbol: "s", title: title,
                                                   notice: notice, isCritical: critical))
                return controller.currentAlert != nil
            }
            check(shown("Done", .aiTasks), "a finished AI task shows by default")
            settings.aiTaskPopups = false
            check(!shown("Done 2", .aiTasks), "finished tasks can be switched off")
            check(shown("Failed", .aiTasks, critical: true), "a failed task always shows")
            settings.setNotice(.downloads, enabled: false)
            check(!shown("Download", .downloads), "finished downloads can be switched off")
            check(shown("Goal", .sports), "other activity banners still show")
            check(!shown("Goal", .sports), "the same highlight again is a duplicate")
            controller.reset()
        }
    }

    // MARK: - View navigation

    private static func navigation() {
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            check(controller.navigableFeatures == [home, music, stats], "views in island order, switched-off ones left out")
            check(!controller.navigate(by: 1), "nothing happens while the island is closed")

            controller.toggle(feature: home)
            check(controller.navigationIndex == 0, "Home is the first view")
            check(controller.navigate(by: 1) && controller.selectedFeature == music, "next view")
            check(controller.navigationDirection == 1, "it comes in from the right")
            check(controller.navigate(by: 1) && controller.selectedFeature == stats, "next view again")
            check(!controller.navigate(by: 1) && controller.selectedFeature == stats, "stops at the last view")
            check(controller.navigate(by: -1) && controller.selectedFeature == music && controller.navigationDirection == -1,
                  "previous view, coming in from the left")
            controller.navigate(by: -1)
            check(!controller.navigate(by: -1) && controller.selectedFeature == home, "stops at the first view")
            check(controller.isOpen, "navigating never closes the island")

            controller.openLauncher()
            controller.navigate(by: 1)
            check(!controller.isLauncherOpen && controller.selectedFeature == music, "navigating closes the Apps launcher")

            // Tabs and the activity selector still work, without a slide.
            controller.select(stats)
            check(controller.selectedFeature == stats && controller.navigationDirection == 0, "picking a view directly still works")
            controller.collapse()
            check(controller.swipeProgress == 0, "no lean left after closing")

            // Works from the Default Home View.
            settings.startView = .feature(music)
            controller.handleTap()
            check(controller.selectedFeature == music && controller.navigationDirection == 0, "opens on the default view, no slide")
            check(controller.navigate(by: 1) && controller.selectedFeature == stats, "and moves on from it")
            controller.collapse()

            // A live activity picked by swiping becomes the one around the notch.
            controller.setLiveActivity(live(.music), for: music)
            controller.setLiveActivity(live(.downloads), for: stats)
            controller.toggle(feature: home)
            controller.navigate(by: 1)
            controller.collapse()
            check(controller.topLiveActivity?.id == music, "an activity reached by swiping is shown around the notch afterwards")
            controller.reset()

            // Keyboard focus is only asked for when opened from the keyboard.
            controller.handleTap()
            check(!controller.wantsKeyFocus, "opening by pointer doesn't take keyboard focus")
            controller.collapse()
            controller.toggleFromKeyboard()
            check(controller.isOpen && controller.wantsKeyFocus, "the shortcut opens the island with keyboard focus")
            controller.toggleFromKeyboard()
            check(!controller.isOpen && !controller.wantsKeyFocus, "closing gives keyboard focus up")
            controller.reset()
        }
        withSettings { settings, _ in
            // One view only: nothing to navigate.
            let registry = FeatureRegistry(settings: settings)
            registry.register(TestFeature(id: home, isHome: true))
            let controller = IslandController(registry: registry, settings: settings)
            registry.debugMarkActive(host: controller)
            controller.handleTap()
            check(controller.navigableFeatures.count == 1 && !controller.navigate(by: 1) && !controller.navigate(by: -1)
                  && controller.selectedFeature == home, "with one view, navigation does nothing")
            controller.reset()
        }
        withSettings { settings, _ in
            // Nothing showing: navigation goes to Home.
            let (controller, _) = island(settings)
            controller.handleTap()
            controller.debugClearSelection()
            check(controller.navigationIndex == nil, "no view selected")
            check(controller.navigate(by: 1) && controller.selectedFeature == home, "with nothing showing, navigation goes to Home")
            controller.reset()
        }
    }

    private static func swipeTracker() {
        var tracker = IslandSwipeTracker()
        tracker.begin()
        check(tracker.change(deltaX: -3, deltaY: 1) == .hold, "tiny movements wait for a direction")
        check(tracker.change(deltaX: -3, deltaY: 0) == .hold, "still undecided")
        if case .consume(let lean) = tracker.change(deltaX: -10, deltaY: 1) {
            check(lean < 0 && lean > -1, "a horizontal swipe leans the content the way it moves")
        } else {
            check(false, "a horizontal swipe is taken")
        }
        var steps: [Int] = []
        for _ in 0..<12 {
            if case .navigate(let step) = tracker.change(deltaX: -10, deltaY: 0) { steps.append(step) }
        }
        check(steps == [1], "content moving left goes to the next view, once per gesture")
        check(tracker.end() == .consume(progress: 0), "the end of our swipe is swallowed")
        check(tracker.momentum(ended: false) == .consume(progress: 0), "its momentum is swallowed")
        check(tracker.momentum(ended: true) == .consume(progress: 0) && tracker.momentum(ended: false) == .pass,
              "until the momentum ends")

        tracker.begin()
        var right: [Int] = []
        for _ in 0..<10 {
            if case .navigate(let step) = tracker.change(deltaX: 12, deltaY: 1) { right.append(step) }
        }
        check(right == [-1], "content moving right goes to the previous view")
        _ = tracker.end()

        tracker.begin()
        var vertical: [IslandSwipeTracker.Output] = []
        for _ in 0..<10 { vertical.append(tracker.change(deltaX: 4, deltaY: 12)) }
        check(vertical.allSatisfy { $0 == .pass }, "vertical scrolling is left alone")
        check(tracker.change(deltaX: 200, deltaY: 0) == .pass, "even if it drifts sideways later")
        check(tracker.end() == .pass && tracker.momentum(ended: false) == .pass, "and so is its momentum")

        tracker.begin()
        var diagonal: [IslandSwipeTracker.Output] = []
        for _ in 0..<6 { diagonal.append(tracker.change(deltaX: -8, deltaY: 7)) }
        check(diagonal.allSatisfy { $0 == .pass }, "a diagonal movement doesn't switch views")
        _ = tracker.end()

        tracker.begin(room: .init(left: true, right: true))
        var inner: [IslandSwipeTracker.Output] = []
        for _ in 0..<10 { inner.append(tracker.change(deltaX: -20, deltaY: 0)) }
        check(inner.allSatisfy { $0 == .pass }, "content that can scroll that way keeps its swipes")
        check(tracker.end() == .pass && tracker.momentum(ended: false) == .pass, "with their end and momentum")

        func stepsTaken(room: IslandSwipeTracker.ScrollRoom, deltaX: CGFloat) -> [Int] {
            tracker.begin(room: room)
            let steps = (0..<10).compactMap { _ -> Int? in
                if case .navigate(let step) = tracker.change(deltaX: deltaX, deltaY: 0) { step } else { nil }
            }
            _ = tracker.end()
            return steps
        }
        check(stepsTaken(room: .init(left: true), deltaX: -20) == [1], "content at its right end lets the next view in")
        check(stepsTaken(room: .init(right: true), deltaX: 20) == [-1], "content at its left end lets the previous view in")
        check(stepsTaken(room: .init(right: true), deltaX: -20).isEmpty, "content with more to show scrolls instead")
        tracker.begin()
        _ = tracker.change(deltaX: 2, deltaY: 0)
        check(tracker.end() == .pass, "a touch that never became a swipe goes to the content, start to end")

        tracker.begin()
        var short: [IslandSwipeTracker.Output] = []
        for _ in 0..<5 { short.append(tracker.change(deltaX: -12, deltaY: 0)) }
        check(!short.contains { if case .navigate = $0 { return true } else { return false } },
              "a short swipe below the threshold doesn't switch views")
        check(tracker.end() == .consume(progress: 0), "and its lean is reset")
    }

    private static func keyCommands() {
        check(IslandKeyCommand.command(keyCode: 123, modifiers: [.numericPad, .function]) == .previousView, "← is previous view")
        check(IslandKeyCommand.command(keyCode: 124, modifiers: [.numericPad, .function]) == .nextView, "→ is next view")
        check(IslandKeyCommand.command(keyCode: 53, modifiers: []) == .close, "Escape closes")
        check(IslandKeyCommand.command(keyCode: 124, modifiers: [.command, .function]) == nil, "⌘→ is left alone")
        check(IslandKeyCommand.command(keyCode: 123, modifiers: [.shift]) == nil, "⇧← is left alone")
        check(IslandKeyCommand.command(keyCode: 125, modifiers: []) == nil, "↓ is left alone (scrolling)")
        check(IslandKeyCommand.command(keyCode: 0, modifiers: []) == nil, "letters are left alone")
    }

    private static func settingsPanes() {
        let listed = SettingsPane.groups.flatMap { $0 }
        check(listed.contains(.personalisation) && listed.contains(.notifications), "Personalisation and Notifications are in the sidebar")
        check(SettingsPane.personalisation.title == "Personalisation" && SettingsPane.notifications.title == "Notifications", "section names")
        check(Set(listed) == Set(SettingsPane.allCases) && listed.count == SettingsPane.allCases.count,
              "every section is in the sidebar exactly once")
        for pane in [SettingsPane.music, .calendar, .systemPerformance, .accessibility, .homeScreen, .activities, .aiAgents] {
            check(listed.contains(pane), "\(pane.title) is in the sidebar")
        }
        check(SettingsPane.homeScreen.rawValue == "homeScreen" && SettingsPane.activities.rawValue == "activities",
              "renamed sections keep their stored names")
        check(SettingsPane.homeScreen.title == "Dashboard" && SettingsPane.about.title == "About & Updates", "Dashboard and About & Updates titles")
        check(SettingsPane.groupTitles.count == SettingsPane.groups.count, "every sidebar group has a heading slot")
        check(SettingsPane.aiAgents.matches("claude") && SettingsPane.systemPerformance.matches("low power")
              && SettingsPane.homeScreen.matches("reorder") && !SettingsPane.fox.matches("spotify"), "search finds settings by what they do")
    }

    private static func onboarding() {
        withSettings { settings, defaults in
            check(OnboardingPolicy.shouldShow(defaults: defaults, settings: settings), "a new install sees the welcome")
            OnboardingPolicy.markShown(defaults: defaults)
            check(OnboardingPolicy.shouldShow(defaults: defaults, settings: settings), "quitting during the welcome shows it again next time")
            OnboardingPolicy.markFinished(defaults: defaults, settings: settings)
            check(!OnboardingPolicy.shouldShow(defaults: defaults, settings: settings), "finished or skipped: never again on its own")
            check(AppSettings(defaults: defaults).onboardingCompleted, "completion survives a restart")
        }
        withSettings { settings, defaults in
            // Someone who used an earlier Beta (before the welcome existed).
            defaults.set(true, forKey: OnboardingPolicy.hasLaunchedBeforeKey)
            settings.startView = .feature(FeatureID("systemStats"))
            let reloaded = AppSettings(defaults: defaults)
            check(!OnboardingPolicy.shouldShow(defaults: defaults, settings: reloaded), "existing users are not sent through the welcome")
            check(reloaded.startView == .feature(FeatureID("systemStats")), "existing preferences are untouched")
        }
        withSettings { settings, defaults in
            // Reset Welcome (testing): shows again at the next launch, settings kept.
            OnboardingPolicy.markShown(defaults: defaults)
            settings.foxCompanionEnabled = false
            OnboardingPolicy.markFinished(defaults: defaults, settings: settings)
            OnboardingPolicy.reset(defaults: defaults, settings: settings)
            let reloaded = AppSettings(defaults: defaults)
            check(OnboardingPolicy.shouldShow(defaults: defaults, settings: reloaded), "Reset Welcome shows it at the next launch")
            check(!reloaded.foxCompanionEnabled, "Reset Welcome keeps the user's settings")
            OnboardingPolicy.markFinished(defaults: defaults, settings: reloaded)
            check(!OnboardingPolicy.shouldShow(defaults: defaults, settings: AppSettings(defaults: defaults)), "finishing again ends it")
        }
        withSettings { settings, defaults in
            // The welcome's choices are ordinary settings: they persist and take effect.
            settings.startView = .feature(stats)
            settings.appearanceMode = .light
            settings.animationStyle = .reduced
            settings.expandOnHover = false
            settings.islandSize = .large
            settings.foxCompanionEnabled = false
            settings.foxAnimationsPaused = true
            settings.onlyCriticalNotices = true
            settings.setNotice(.phones, enabled: false)
            let reloaded = AppSettings(defaults: defaults)
            check(reloaded.startView == .feature(stats) && reloaded.appearanceMode == .light
                  && reloaded.animationStyle == .reduced && !reloaded.expandOnHover && reloaded.islandSize == .large,
                  "island choices from the welcome survive a restart")
            check(!reloaded.foxCompanionEnabled && reloaded.foxAnimationsPaused, "fox choices survive a restart")
            check(reloaded.onlyCriticalNotices && !reloaded.isNoticeEnabled(.phones), "banner choices survive a restart")
            let (controller, _) = island(reloaded)
            check(controller.prefersReducedMotion, "the animation choice takes effect")
            controller.handleTap()
            check(controller.selectedFeature == stats, "Finish Setup's island opens on the chosen view")
            controller.collapse()
        }
        check(OnboardingStep.allCases.first == .welcome && OnboardingStep.allCases.last == .done
              && OnboardingStep.allCases.count == 6, "welcome steps in order")
        check(TourItem.allCases.compactMap(\.feature) == [.music, .calendar, .systemStats, .aiUsage, .home],
              "the tour previews real features")
        check(TourItem.allCases.allSatisfy { !$0.detail.isEmpty && !$0.headline.isEmpty }, "every tour page has text")

        // The fox preview runs its own fox with the real reactions.
        let preview = FoxPreviewModel()
        let world = FoxWorld(island: .idle, islandHalfWidth: 56, canvasHalfWidth: 220, isMusicPlaying: false, tempoBPM: nil)
        _ = preview.brain.step(now: .now, world: world)
        for demo in FoxPreviewModel.Demo.allCases {
            check(demo.reaction.symbol != nil, "fox preview reaction \(demo.rawValue) has a symbol")
        }
        preview.play(.hello)
        _ = preview.brain.step(now: .now.addingTimeInterval(0.05), world: world)
        check(preview.brain.currentReaction?.kind == .greeting, "the fox preview plays the greeting")
    }

    private static func navigationHint() {
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            controller.toggle(feature: home)
            check(controller.showsNavigationHint, "the first opening shows the navigation tip")
            let withTip = controller.layout.size.height
            controller.navigationLearned()
            check(withTip - controller.layout.size.height == IslandController.navigationHintHeight,
                  "the tip gets its own space below the content")
            settings.navigationHintLearned = false
            controller.collapse()
            check(!controller.showsNavigationHint, "closing hides it")
            controller.toggle(feature: home)
            controller.collapse()
            controller.toggle(feature: home)
            controller.collapse()
            check(settings.navigationHintsShown == IslandController.navigationHintLimit, "counted per opening")
            controller.toggle(feature: home)
            check(!controller.showsNavigationHint, "not after the first few openings")
            controller.collapse()
        }
        withSettings { settings, _ in
            let (controller, _) = island(settings)
            controller.toggle(feature: home)
            controller.navigate(by: 1)
            check(!controller.showsNavigationHint && settings.navigationHintLearned, "changing view by swipe or arrows ends the tip")
            controller.collapse()
            controller.toggle(feature: home)
            check(!controller.showsNavigationHint, "and it doesn't come back")
            controller.collapse()
        }
    }
    /// The Focus timer: defaults, priorities, and the timer's model (a
    /// scratch suite; no real timer is left running).
    private static func focus() {
        withSettings { settings, defaults in
            check(settings.isFeatureEnabled(.focus), "Focus is on by default")
            check(settings.focusMinutes == 25 && settings.focusShortBreakMinutes == 5 && settings.focusLongBreakMinutes == 15
                  && settings.focusRounds == 4, "Pomodoro defaults are 25 / 5 / 15, four rounds")
            check(!settings.focusAutoContinue && settings.focusSound && !settings.focusSystemNotifications,
                  "no auto-continue, sound on, macOS notification off by default")
            check(settings.focusBreakScreen, "full-screen breaks are on by default")
            check(settings.focusProfiles.map(\.name) == ["Deep Work", "Coding", "Study", "Reading", "Gaming", "Custom"],
                  "the six built-in Focus profiles")
            let custom = settings.focusProfile
            check(custom.name == "Custom" && custom.focusMinutes == 25 && custom.shortBreakMinutes == 5
                  && custom.longBreakMinutes == 15 && custom.rounds == 4 && custom.breakScreen,
                  "Custom is selected and keeps the earlier lengths")
            check(!settings.focusDistractionControl && !settings.focusCountdownSound && settings.focusBreakStyle == .system,
                  "distraction control and countdown ticks off, break screen follows the system")
            let copy = settings.duplicateFocusProfile(custom.id)
            settings.updateFocusProfile(copy!) { $0.focusMinutes = 90 }
            check(settings.focusProfile.id == copy && settings.focusProfile.focusMinutes == 90 && settings.focusProfile.name == "Custom copy",
                  "a duplicated profile is selected and edited on its own")
            check(AppSettings(defaults: defaults).focusProfile.focusMinutes == 90, "profiles survive a restart")
            settings.deleteFocusProfile(copy!)
            check(settings.focusProfile.name == "Custom" && settings.focusProfiles.count == 6, "deleting falls back to Custom")
            check(settings.isNoticeEnabled(.focus) && settings.isIndicatorEnabled(.focus), "Focus banner and indicator on by default")
            check(settings.isFoxReactionEnabled(.focus), "the fox's Focus reactions are on by default")
        }
        check(ActivityPriority.focus > ActivityPriority.music, "a running session outranks music beside the notch")
        var rules = FocusProfile(name: "T", symbol: "x", focus: 1, shortBreak: 1, longBreak: 1, rounds: 2)
        rules.blockedApps = [FocusApp(bundleID: "com.example.chat", name: "Chat")]
        check(rules.isDistraction("com.example.chat") && !rules.isDistraction("com.example.editor"), "listed apps are distractions")
        rules.allowedApps = [FocusApp(bundleID: "com.example.editor", name: "Editor")]
        check(rules.isDistraction("com.example.web") && !rules.isDistraction("com.example.editor"),
              "with allowed apps, every other app is a distraction")
        check(!rules.isDistraction("com.apple.finder") && !rules.isDistraction(Bundle.main.bundleIdentifier) && !rules.isDistraction(nil),
              "Finder and FOXNOTCH are never distractions")
        check(ActivityCategory.inferred(for: .focus, indicator: .focus) == .interactive, "Focus is in the interactive tier")

        let suite = "foxnotch-focus-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = FocusTimer.Config(focus: 60, shortBreak: 30, longBreak: 45, rounds: 2, autoContinue: false)
        let timer = FocusTimer(defaults: defaults, config: { config })
        var finished: [FocusOutcome] = []
        timer.onFinish = { outcome, _ in finished.append(outcome) }
        let start = Date()
        timer.start(.focus, label: "  Write the report  ", now: start)
        check(timer.session?.label == "Write the report" && timer.session?.round == 1, "a session starts with a trimmed label, round 1")
        timer.pause(now: start.addingTimeInterval(20))
        check(timer.session?.remaining(at: start.addingTimeInterval(500)) == 40, "a paused session's time stands still")
        let reloaded = FocusTimer(defaults: defaults, config: { config })
        check(reloaded.session?.isPaused == true && reloaded.session?.remaining(at: Date()) == 40, "a paused session survives a restart")
        reloaded.suspend()
        timer.resume(now: start.addingTimeInterval(100))
        timer.checkDue(now: start.addingTimeInterval(140))
        check(timer.session == nil && finished.count == 1 && timer.completedRounds == 1, "a session ends once, on time")
        check(timer.nextKind == .shortBreak && timer.justFinished?.kind == .focus, "focus is followed by a break, shown as done")
        timer.start(.timer, label: nil, now: start)
        timer.stop()
        check(timer.session == nil && finished.count == 1, "stopping a timer doesn't count as finishing it")
        timer.start(.shortBreak, label: nil, now: start)
        timer.endBreakEarly(now: start.addingTimeInterval(10))
        check(timer.session == nil && finished.count == 1 && timer.lastFinished?.kind == .shortBreak
              && timer.completedRounds == 1 && timer.nextKind == .focus,
              "End Break ends a break quietly and moves on to focus")
        timer.start(.focus, label: nil, now: start)
        timer.endBreakEarly(now: start)
        check(timer.session?.kind == .focus, "End Break never ends a focus session")
        timer.stop()
        timer.suspend()
        check(FocusFormat.clock(24 * 60 + 12.2) == "24:13" && FocusFormat.clock(3900) == "1:05:00", "time left reads like a clock")
    }

    /// Smart Reactive Island: the glow's mood comes only from real state.
    private static func reactiveIsland() {
        func live(_ indicator: IslandIndicator?, _ state: ActivityState = .active, ambient: Bool = false) -> LiveActivity {
            LiveActivity(priority: 1, leadingWidth: 10, trailingWidth: 10, leading: AnyView(EmptyView()),
                         trailing: AnyView(EmptyView()), isAmbient: ambient, indicator: indicator, state: state)
        }
        func alert(_ notice: IslandNotice, critical: Bool = false) -> IslandAlert {
            var alert = IslandAlert(duration: 2, contentHeight: 40, content: AnyView(EmptyView()), notice: notice)
            alert.isCritical = critical
            return alert
        }
        let id = FeatureID("test")
        check(IslandMood.resolve(mode: .idle, alert: nil, live: nil) == .idle, "nothing going on: idle")
        check(IslandMood.resolve(mode: .live(id), alert: nil, live: live(.music)) == .music, "music playing")
        check(IslandMood.resolve(mode: .live(id), alert: nil, live: live(.music, .paused)) == .idle, "paused music is idle")
        check(IslandMood.resolve(mode: .live(id), alert: nil, live: live(.aiTasks)) == .working, "an AI agent working")
        check(IslandMood.resolve(mode: .live(id), alert: nil, live: live(.aiTasks, .completed)) == .success, "an AI task done")
        check(IslandMood.resolve(mode: .live(id), alert: nil, live: live(.focus)) == .focus, "Focus is calm")
        check(IslandMood.resolve(mode: .live(id), alert: nil, live: live(nil, ambient: true)) == .idle, "Home's ambient items stay idle")
        check(IslandMood.resolve(mode: .alert(UUID()), alert: alert(.power), live: nil) == .energy, "charger changes")
        check(IslandMood.resolve(mode: .alert(UUID()), alert: alert(.battery), live: nil) == .lowBattery, "low battery")
        check(IslandMood.resolve(mode: .alert(UUID()), alert: alert(.volume), live: nil) == .adjusting, "volume keys")
        check(IslandMood.resolve(mode: .alert(UUID()), alert: alert(.aiTasks, critical: true), live: nil) == .lowBattery,
              "a failed AI task warns, not celebrates")
        check(IslandMood.resolve(mode: .expanded(nil), alert: nil, live: live(.music)) == .neutral, "opened island keeps its glow")
        withSettings { settings, _ in check(settings.reactiveIsland, "reactive glow is on by default") }
    }

    /// The user's order of the island's views (Apps tiles, header, swiping).
    private static func viewOrder() {
        let all = ["home", "music", "calendar", "aiUsage", "systemStats", "focus"]
        check(AppSettings.ordered(all, by: []) == all, "no saved order keeps the default order")
        check(AppSettings.ordered(all, by: ["focus", "music"]) == ["focus", "music", "home", "calendar", "aiUsage", "systemStats"],
              "saved ids come first, the rest keep their default order")
        check(AppSettings.ordered(all, by: ["gone", "calendar"]).first == "calendar", "an unknown saved id is ignored")
        withSettings { settings, defaults in
            check(settings.featureOrder.isEmpty, "default order by default")
            // Calendar is switched off (not shown); dragging Focus first
            // among the shown tiles keeps Calendar in its place.
            settings.setFeatureOrder(visible: ["focus", "home", "music", "aiUsage", "systemStats"], all: all)
            check(settings.ordered(all) == ["focus", "home", "calendar", "music", "aiUsage", "systemStats"],
                  "reordering shown tiles keeps a hidden one's place")
            check(AppSettings(defaults: defaults).featureOrder == settings.featureOrder, "the order survives a restart")
            settings.resetFeatureOrder()
            check(settings.ordered(all) == all && AppSettings(defaults: defaults).featureOrder.isEmpty, "Restore Default Layout")
        }
        // Reset All Settings: preferences back to defaults, onboarding kept.
        withSettings { settings, defaults in
            settings.featureOrder = ["focus"]
            settings.appearanceMode = .light
            settings.glowIntensity = 0.2
            settings.setFeature(.focus, enabled: false)
            settings.setNotice(.wifi, enabled: false)
            settings.focusMinutes = 50
            settings.onboardingCompleted = true
            settings.resetAll()
            check(settings.featureOrder.isEmpty && settings.appearanceMode == .dark && settings.glowIntensity == 0.7
                  && settings.isFeatureEnabled(.focus) && settings.isNoticeEnabled(.wifi) && settings.focusMinutes == 25,
                  "Reset All Settings restores the defaults")
            let reloaded = AppSettings(defaults: defaults)
            check(reloaded.appearanceMode == .dark && reloaded.focusMinutes == 25 && reloaded.isNoticeEnabled(.wifi),
                  "the reset survives a restart")
            check(reloaded.onboardingCompleted, "the reset keeps onboarding done")
        }
    }

    /// Low Power Mode and "unseen" rules, and the shared background clock.
    private static func energy() {
        let energy = EnergyMonitor.shared
        let followed = energy.followsLowPowerMode
        defer { energy.followsLowPowerMode = followed; energy.debugSet(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, unseen: false) }

        energy.followsLowPowerMode = true
        energy.debugSet(lowPower: false, unseen: false)
        check(!energy.isSaving && energy.intervalScale == 1, "energy: normal power saves nothing")
        check(energy.frameRate(30) == 30 && energy.frameRate(6) == 6, "energy: normal frame rates unchanged")
        energy.debugSet(lowPower: true)
        check(energy.isSaving && energy.intervalScale == 2, "energy: Low Power Mode doubles intervals")
        check(energy.frameRate(30) == 15 && energy.frameRate(20) == 10, "energy: Low Power Mode halves frame rates")
        check(energy.frameRate(6) == 4, "energy: frame rate never under its floor")
        energy.followsLowPowerMode = false
        check(!energy.isSaving && energy.frameRate(30) == 30, "energy: setting off ignores Low Power Mode")
        energy.debugSet(unseen: true)
        check(!energy.animationsRunning, "energy: unseen island stops animations")
        energy.debugSet(lowPower: false, unseen: false)
        check(energy.animationsRunning, "energy: visible island animates")

        // Fox schedule: same intervals normally, stretched (to at most 4 fps) in Low Power Mode.
        let brain = FoxBrain()
        func intervals(_ slowdown: Double) -> TimeInterval {
            var dates = FoxTimelineSchedule(brain: brain, slowdown: slowdown).entries(from: Date(timeIntervalSince1970: 0), mode: .normal)
            let first = dates.next()!, second = dates.next()!
            return second.timeIntervalSince(first)
        }
        check(abs(intervals(1) - brain.frameInterval) < 0.0001, "energy: fox frame rate unchanged normally")
        check(abs(intervals(2) - min(brain.frameInterval * 2, max(brain.frameInterval, 0.25))) < 0.0001 && intervals(2) > intervals(1),
              "energy: fox frame rate lowered in Low Power Mode")

        // Shared clock: jobs fire when due, intervals respect the tick, the
        // timer runs only while something is scheduled.
        let clock = CoarseClock.shared
        let baseline = clock.debugJobCount
        let start = Date()
        var fired: [String] = []
        clock.schedule("test.a", every: 30) { fired.append("a") }
        clock.schedule("test.b", every: 1) { fired.append("b") }   // raised to the tick
        check(clock.debugTimerRunning, "clock: timer runs with jobs")
        clock.debugFire(at: start.addingTimeInterval(10))
        check(fired.isEmpty, "clock: nothing before it's due")
        clock.debugFire(at: start.addingTimeInterval(CoarseClock.tick + 1))
        check(fired == ["b"], "clock: short job raised to the tick and fires")
        clock.debugFire(at: start.addingTimeInterval(31))
        check(fired.filter { $0 == "a" }.count == 1, "clock: each job fires on its own interval")
        clock.debugFire(at: start.addingTimeInterval(32))
        check(fired.filter { $0 == "a" }.count == 1, "clock: a job doesn't fire twice in one interval")
        clock.cancel("test.a")
        clock.cancel("test.b")
        check(clock.debugJobCount == baseline, "clock: jobs cancelled")
        if baseline == 0 { check(!clock.debugTimerRunning, "clock: timer stops with no jobs") }
    }

    private static func smartActivityStack() {
        withSettings { settings, defaults in
            let (controller, _) = island(settings)
            check(controller.activityStack.isEmpty, "stack starts empty with no active activities")
            check(controller.stackOverflowCount == 0, "overflow count is 0 when empty")

            // Settings defaults and persistence
            check(settings.activityAutoSwitch, "auto-switch defaults on")
            check(settings.activityStackIndicators, "stack indicators default on")
            check(settings.activityAntiFlickerSeconds == 3.0, "anti-flicker defaults to 3s")
            check(settings.activityCompletedTTL == 15.0, "completed TTL defaults to 15s")

            settings.activityAutoSwitch = false
            settings.activityStackIndicators = false
            settings.setActivityCategory(.passive, enabled: false)
            settings.moveActivityCategory(.media, by: -1)
            let reloaded = AppSettings(defaults: defaults)
            check(!reloaded.activityAutoSwitch && !reloaded.activityStackIndicators, "stack toggles persist")
            check(!reloaded.isActivityCategoryEnabled(.passive), "disabled category persists")
            check(reloaded.priority(for: .media) > reloaded.priority(for: .interactive), "custom priority reorder persists")
            settings.resetActivityStackDefaults()
            check(settings.activityAutoSwitch && settings.isActivityCategoryEnabled(.passive) && settings.activityCategoryPriorities.isEmpty,
                  "resetActivityStackDefaults restores defaults")

            // Single & multiple simultaneous activities ordered by priority
            let mediaItem = LiveActivity(
                priority: ActivityPriority.music,
                leadingWidth: 40, trailingWidth: 40,
                leading: AnyView(EmptyView()), trailing: AnyView(EmptyView()),
                indicator: .music, category: .media, state: .active, subtitle: "Track 1"
            )
            let bgItem = LiveActivity(
                priority: ActivityPriority.transfer,
                leadingWidth: 40, trailingWidth: 40,
                leading: AnyView(EmptyView()), trailing: AnyView(EmptyView()),
                indicator: .downloads, category: .background, state: .active, subtitle: "Downloading"
            )
            let taskItem = LiveActivity(
                priority: ActivityPriority.aiTask,
                leadingWidth: 40, trailingWidth: 40,
                leading: AnyView(EmptyView()), trailing: AnyView(EmptyView()),
                indicator: .aiTasks, category: .interactive, state: .active, subtitle: "Running"
            )

            settings.activityAntiFlickerSeconds = 0
            controller.setLiveActivity(bgItem, for: stats)
            check(controller.activityStack.count == 1 && controller.stackOverflowCount == 0, "one activity has no overflow")
            check(controller.topLiveActivity?.id == stats, "single activity shows in collapsed island")

            controller.setLiveActivity(mediaItem, for: music)
            check(controller.activityStack.count == 2 && controller.stackOverflowCount == 1, "two activities show +1 overflow")
            check(controller.activityStack.first?.id == music, "higher priority media ranks above background")

            // Paused state demotes below active equal-tier item
            var pausedMedia = mediaItem
            pausedMedia.state = .paused
            controller.setLiveActivity(pausedMedia, for: music)
            check(controller.activityStack.first(where: { $0.id == music })?.state == .paused, "paused state reflected in stack")

            // Disabled category hides from stack without removing underlying live activity
            settings.setActivityCategory(.background, enabled: false)
            check(!controller.activityStack.contains { $0.id == stats }, "disabled category excluded from stack")
            check(controller.liveActivities[stats] != nil, "disabled category keeps underlying live activity")
            settings.setActivityCategory(.background, enabled: true)

            // Cycling between stacked activities
            controller.setLiveActivity(mediaItem, for: music)
            controller.handleTap()
            let firstSelected = controller.selectedFeature
            check(controller.cycleActivity(by: 1), "cycleActivity advances to next activity")
            check(controller.selectedFeature != firstSelected, "cycleActivity changes selected feature")

            // Stack overview open/close
            controller.toggleStackOverview()
            check(controller.isStackOverviewOpen, "toggleStackOverview opens stack overview")
            controller.collapse()
            check(!controller.isStackOverviewOpen, "collapse closes stack overview")

            // Dismissal and re-entry on state change
            controller.setLiveActivity(taskItem, for: music)
            controller.dismissActivity(music)
            check(!controller.activityStack.contains { $0.id == music }, "dismissed activity removed from stack")
            var updatedTask = taskItem
            updatedTask.subtitle = "Updated"
            controller.setLiveActivity(updatedTask, for: music)
            check(controller.activityStack.contains { $0.id == music }, "state update re-surfaces dismissed activity")

            // Anti-flicker cooldown blocks non-critical switch, allows urgent alert
            let now = Date()
            let current = StackedActivity(
                id: music, category: .media, state: .active, title: "Music", subtitle: nil,
                symbolName: "music.note", basePriority: 100, effectivePriority: 100,
                isAmbient: false, isDismissible: true, isPinned: false, indicator: .music,
                updatedAt: now, expiresAt: nil
            )
            let higherNonUrgent = StackedActivity(
                id: stats, category: .interactive, state: .active, title: "Task", subtitle: nil,
                symbolName: "sparkles", basePriority: 110, effectivePriority: 110,
                isAmbient: false, isDismissible: true, isPinned: false, indicator: .aiTasks,
                updatedAt: now, expiresAt: nil
            )
            let urgentAlert = StackedActivity(
                id: stats, category: .critical, state: .alert, title: "Alert", subtitle: nil,
                symbolName: "exclamationmark.triangle", basePriority: 1000, effectivePriority: 1025,
                isAmbient: false, isDismissible: true, isPinned: false, indicator: nil,
                updatedAt: now, expiresAt: nil
            )
            check(!ActivityStackPolicy.canAutoSwitch(
                from: current, to: higherNonUrgent, autoSwitchEnabled: true,
                cooldown: 5.0, lastSwitchDate: now.addingTimeInterval(-1), now: now
            ), "anti-flicker blocks non-critical switch during cooldown")
            check(ActivityStackPolicy.canAutoSwitch(
                from: current, to: urgentAlert, autoSwitchEnabled: true,
                cooldown: 5.0, lastSwitchDate: now.addingTimeInterval(-1), now: now
            ), "critical/alert bypasses anti-flicker cooldown")
            check(!ActivityStackPolicy.canAutoSwitch(
                from: current, to: higherNonUrgent, autoSwitchEnabled: false,
                cooldown: 0, lastSwitchDate: nil, now: now
            ), "auto-switch off keeps current non-urgent activity")

            controller.reset()
            check(controller.activityStack.isEmpty, "reset clears activity stack cleanly")
        }
    }
}

private final class TestFeature: IslandFeature {
    let id: FeatureID
    let isHome: Bool
    var title: String { id.rawValue }
    let symbolName = "circle"
    let summary = ""
    let expandedContentHeight: CGFloat = 100

    init(id: FeatureID, isHome: Bool = false) {
        self.id = id
        self.isHome = isHome
    }

    func activate(host: IslandHost) {}
    func deactivate() {}
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}
#endif
