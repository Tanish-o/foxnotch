#if DEBUG
import AppKit
import SwiftUI

/// Automated checks for the home screen (no test target exists yet).
/// Run: FoxNotch.app/Contents/MacOS/FoxNotch --test-home
/// Uses a scratch folder; never touches the user's saved layouts.
@MainActor
enum HomeSelfTest {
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
        let scratch = FileManager.default.temporaryDirectory.appending(path: "foxnotch-home-test-\(UUID().uuidString)")
        LayoutPersistenceManager.debugFolder = scratch
        defer { try? FileManager.default.removeItem(at: scratch) }

        packing()
        geometry()
        migration()
        registryAndPresets()
        persistence()
        editing()
        canvasChanges()
        islandIntegration()
        dataHub()

        try? FileManager.default.removeItem(at: scratch)
        print("Home self-test: \(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    private static func packing() {
        let a = WidgetInstance(kind: .digitalClock, size: .wide)
        let b = WidgetInstance(kind: .date, size: .small)
        let c = WidgetInstance(kind: .fox, size: .medium)
        let d = WidgetInstance(kind: .cpu, size: .small)
        let e = WidgetInstance(kind: .calendar, size: .wide)
        let result = HomeGridPacker.pack([a, b, c, d, e], columns: 6, rows: 2)
        check(result.placements[a.id] == GridRect(column: 0, row: 0, columns: 2, rows: 1), "wide clock at 0,0")
        check(result.placements[b.id] == GridRect(column: 2, row: 0, columns: 1, rows: 1), "date at 2,0")
        check(result.placements[c.id] == GridRect(column: 3, row: 0, columns: 2, rows: 2), "medium fox at 3,0")
        check(result.placements[d.id] == GridRect(column: 5, row: 0, columns: 1, rows: 1), "cpu at 5,0")
        check(result.placements[e.id] == GridRect(column: 0, row: 1, columns: 2, rows: 1), "calendar fills the gap at 0,1")
        check(result.overflow.isEmpty, "no overflow")
        check(result.usedColumns == 6, "all columns used")

        // Too many widgets: the extras are reported, not lost.
        let many = (0..<6).map { _ in WidgetInstance(kind: .cpu, size: .medium) }
        let crowded = HomeGridPacker.pack(many, columns: 4, rows: 2)
        check(crowded.placements.count == 2 && crowded.overflow.count == 4, "overflow reported")
        // A widget taller than the grid never fits.
        let tall = HomeGridPacker.pack([WidgetInstance(kind: .analogClock, size: .tall)], columns: 4, rows: 1)
        check(tall.overflow.count == 1, "tall widget in a 1-row grid overflows")
        // Every starter: all widgets placed inside the canvas, none
        // overlapping, spacing kept.
        for starter in HomePresets.starters {
            let layout = starter.make()
            let canvas = HomeCanvas.size(for: layout)
            let rects = layout.widgets.map { $0.frame!.rect(in: canvas) }
            check(layout.widgets.allSatisfy { $0.frame != nil } && layout.canvasHeight != nil, "starter \(starter.name) is positioned")
            check(rects.allSatisfy { CGRect(origin: .zero, size: canvas).insetBy(dx: -0.5, dy: -0.5).contains($0) }, "starter \(starter.name) inside its canvas")
            var clash = false
            for (i, rect) in rects.enumerated() where HomeCanvas.conflicts(rect, with: rects.enumerated().filter { $0.offset != i }.map(\.element), spacing: layout.spacing - 1) { clash = true }
            check(!clash, "starter \(starter.name) has no overlapping widgets")
        }
    }

    private static func geometry() {
        let canvas = CGSize(width: 580, height: 140)
        // Fitting keeps widgets inside and at least their minimum size.
        let fitted = HomeCanvas.fit(CGRect(x: 560, y: -20, width: 10, height: 10), minimum: CGSize(width: 70, height: 48), in: canvas)
        check(fitted == CGRect(x: 510, y: 0, width: 70, height: 48), "fit clamps size and position")
        check(HomeCanvas.fit(CGRect(x: 0, y: 0, width: 900, height: 400), minimum: .zero, in: canvas).size == canvas, "fit caps at the canvas")

        // Overlap and spacing.
        let a = CGRect(x: 0, y: 0, width: 100, height: 60)
        check(HomeCanvas.conflicts(CGRect(x: 50, y: 10, width: 100, height: 60), with: [a], spacing: 8), "overlap detected")
        check(HomeCanvas.conflicts(CGRect(x: 104, y: 0, width: 100, height: 60), with: [a], spacing: 8), "too close detected")
        check(!HomeCanvas.conflicts(CGRect(x: 108, y: 0, width: 100, height: 60), with: [a], spacing: 8), "exact spacing is fine")
        check(!HomeCanvas.conflicts(CGRect(x: 100, y: 0, width: 100, height: 60), with: [a], spacing: 0), "touching with no spacing is fine")
        check(!HomeCanvas.conflicts(CGRect(x: 0, y: 70, width: 100, height: 60), with: [a], spacing: 8), "below with a gap is fine")

        // Nearest free spot.
        let free = HomeCanvas.nearestFree(for: CGRect(x: 40, y: 0, width: 100, height: 60), avoiding: [a], spacing: 8, in: canvas)
        check(free == CGRect(x: 108, y: 0, width: 100, height: 60), "dropped on a widget moves beside it")
        let full = CGRect(origin: .zero, size: canvas)
        check(HomeCanvas.nearestFree(for: a, avoiding: [full], spacing: 0, in: canvas) == nil, "no room reported")

        // Snapping.
        let snapped = HomeCanvas.snapMove(CGRect(x: 111, y: 3, width: 100, height: 60), to: [a], spacing: 8, in: canvas)
        check(snapped.origin == CGPoint(x: 108, y: 0), "snaps beside a neighbour with the spacing")
        let free2 = HomeCanvas.snapMove(CGRect(x: 300, y: 40, width: 100, height: 60), to: [a], spacing: 8, in: canvas)
        check(free2.origin == CGPoint(x: 300, y: 40), "no snap far from targets")
        let centred = HomeCanvas.snapMove(CGRect(x: 238, y: 36, width: 100, height: 60), to: [], spacing: 8, in: canvas)
        check(centred.origin == CGPoint(x: 240, y: 40), "snaps to canvas centre")
        let resized = HomeCanvas.snapResize(CGRect(x: 0, y: 70, width: 575, height: 67), to: [], spacing: 8, in: canvas)
        check(resized.size == CGSize(width: 580, height: 70), "resize snaps to canvas edges")

        // Placement and tidy.
        let placed = HomeCanvas.place(CGSize(width: 100, height: 60), near: nil, avoiding: [a], spacing: 8, allowsOverlap: false, in: canvas)
        check(placed == CGRect(x: 108, y: 0, width: 100, height: 60), "new widget goes to the first free spot")
        let atPoint = HomeCanvas.place(CGSize(width: 100, height: 60), near: CGPoint(x: 400, y: 100), avoiding: [a], spacing: 8, allowsOverlap: false, in: canvas)
        check(atPoint == CGRect(x: 350, y: 70, width: 100, height: 60), "dropped widget is centred on the pointer")
        let overlapping = HomeCanvas.place(CGSize(width: 100, height: 60), near: CGPoint(x: 50, y: 30), avoiding: [a], spacing: 8, allowsOverlap: true, in: canvas)
        check(overlapping == a, "with overlap allowed it goes exactly there")
        let messy = [CGRect(x: 300, y: 70, width: 100, height: 60), CGRect(x: 20, y: 3, width: 100, height: 60), CGRect(x: 200, y: 5, width: 50, height: 50)]
        let tidy = HomeCanvas.tidy(messy, spacing: 8, alignment: .leading, in: canvas)
        check(tidy[1].origin == .zero && tidy[2].origin == CGPoint(x: 108, y: 0) && tidy[0].origin == CGPoint(x: 166, y: 0), "tidy packs in reading order")
        check(tidy.map(\.size) == messy.map(\.size), "tidy keeps sizes")
        let centredTidy = HomeCanvas.tidy(messy, spacing: 8, alignment: .center, in: canvas)
        check(abs(centredTidy.map(\.minX).min()! - (canvas.width - centredTidy.map(\.maxX).max()!)) <= 1, "tidy centres the group")

        // Normalised frames.
        let frame = WidgetFrame(CGRect(x: 58, y: 14, width: 116, height: 70), in: canvas)
        check(frame.rect(in: canvas) == CGRect(x: 58, y: 14, width: 116, height: 70), "frame round-trips")
        let wide = frame.rect(in: CGSize(width: 700, height: 280))
        check(abs(wide.minX - 70) < 0.01 && abs(wide.minY - 28) < 0.01, "frame stays proportional on a bigger canvas")
    }

    private static func migration() {
        // A layout saved by the grid version (no frames, no canvas height).
        let json = """
        {"version":1,"activeID":"11111111-1111-1111-1111-111111111111","layouts":[{"id":"11111111-1111-1111-1111-111111111111",
        "name":"Mine","columns":6,"rows":2,"density":"regular","spacing":8,"alignment":"center","width":"standard",
        "collapsedLeading":"time","collapsedTrailing":"none",
        "theme":{"background":"none","backgroundColor":{"red":0,"green":0,"blue":0,"alpha":1},"gradientStart":{"red":0,"green":0,"blue":0,"alpha":1},
        "gradientEnd":{"red":0,"green":0,"blue":0,"alpha":1},"gradientAngle":90,"backgroundDim":0.3,"widgetStyle":"glass","widgetOpacity":0.07,
        "accent":{"red":1,"green":0,"blue":0,"alpha":1},"fontDesign":"rounded","fontScale":1,"cornerRadius":14,"glowIntensity":1,"ambientIntensity":0},
        "widgets":[{"id":"22222222-2222-2222-2222-222222222222","kind":"digitalClock","size":"wide","options":{"label":{"string":{"_0":"Home"}}}},
        {"id":"33333333-3333-3333-3333-333333333333","kind":"fox","size":"medium","options":{}},
        {"id":"44444444-4444-4444-4444-444444444444","kind":"cpu","size":"small","options":{}}]}]}
        """
        try? FileManager.default.createDirectory(at: LayoutPersistenceManager.folder, withIntermediateDirectories: true)
        try? Data(json.utf8).write(to: LayoutPersistenceManager.fileURL)
        let loaded = LayoutPersistenceManager.load()
        check(loaded != nil, "grid-version layout still loads")
        guard let layout = loaded?.active else { return }
        check(layout.name == "Mine" && layout.widgets.count == 3 && layout.collapsedLeading == .time && layout.theme.accent.red == 1,
              "migration keeps name, widgets, collapsed items and theme")
        check(layout.widgets[0].options["label"] == .string("Home"), "migration keeps widget settings")
        check(layout.canvasHeight == 140, "canvas height comes from the old rows")
        let canvas = HomeCanvas.size(for: layout)
        let rects = layout.widgets.map { $0.frame?.rect(in: canvas) ?? .null }
        // Old grid: columns 90 pt wide, 8 pt gaps, 5 columns used, centred.
        check(abs(rects[0].width - 188) < 0.5 && abs(rects[0].height - 66) < 0.5, "clock keeps its grid size")
        check(abs(rects[1].minX - (rects[0].maxX + 8)) < 0.5 && abs(rects[1].height - 140) < 0.5, "fox keeps its grid place")
        check(abs(rects[0].minX - (580 - (rects[2].maxX - rects[0].minX)) / 2) < 1, "old centring kept")
        check(layout.migrated() == layout, "migration runs once")
        check(layout.theme.widgetStyle == .glass, "a customised theme keeps its widget style")
        check(layout.theme.glassAppearance == .system, "older files open with System glass")
        var light = layout.theme
        light.glassAppearance = .light
        let reloaded = try? JSONDecoder().decode(HomeTheme.self, from: JSONEncoder().encode(light))
        check(reloaded?.glassAppearance == .light, "the glass appearance is saved")
        light.glassAppearance = .system
        check(light.glassAppearanceChoice == nil && light == layout.theme, "System glass saves like before")

        // Version 2 file with the untouched default theme: widgets become
        // borderless; a deliberately styled layout is kept.
        var untouched = HomePresets.foxnotchDefault()
        untouched.theme = HomeTheme.legacyDefault
        var styled = HomePresets.foxnotchDefault()
        styled.id = UUID()
        styled.theme = HomeTheme.legacyDefault
        styled.theme.widgetOpacity = 0.12
        var old = HomeConfiguration(layouts: [untouched, styled], activeID: untouched.id)
        old.version = 2
        LayoutPersistenceManager.save(old)
        let upgraded = LayoutPersistenceManager.load()
        check(upgraded?.layouts[0].theme.widgetStyle == .plain, "untouched default theme becomes borderless")
        check(upgraded?.layouts[1].theme.widgetStyle == .glass && upgraded?.layouts[1].theme.widgetOpacity == 0.12, "customised glass kept")
        check(upgraded?.layouts.map(\.widgets) == old.layouts.map(\.widgets), "positions untouched by the style change")
        check(upgraded?.version == HomeConfiguration.currentVersion, "upgraded in memory")
        LayoutPersistenceManager.save(HomeConfiguration(layouts: [styled], activeID: styled.id))
        check(LayoutPersistenceManager.load()?.layouts[0].theme.widgetStyle == .glass, "version 3 files are never restyled")
        check(HomeTheme().widgetStyle == .plain && HomePresets.foxnotchDefault().theme.widgetStyle == .plain, "new layouts are borderless")
        try? FileManager.default.removeItem(at: LayoutPersistenceManager.fileURL)
    }

    private static func registryAndPresets() {
        let kinds = WidgetRegistry.all.map(\.kind)
        check(Set(kinds).count == kinds.count, "widget kinds are unique")
        for definition in WidgetRegistry.all {
            check(definition.sizes.contains(definition.defaultSize), "\(definition.title) default size is offered")
            check(Set(definition.options.map(\.key)).count == definition.options.count, "\(definition.title) option keys unique")
        }
        for starter in HomePresets.starters {
            for widget in starter.make().widgets {
                let definition = WidgetRegistry.definition(widget.kind)
                check(definition != nil, "starter \(starter.name): \(widget.kind.rawValue) exists")
                check(definition?.availability.isAvailable == true, "starter \(starter.name): \(widget.kind.rawValue) is available")
                check(definition?.sizes.contains(widget.size) == true, "starter \(starter.name): \(widget.kind.rawValue) size \(widget.size) offered")
            }
        }
        // Unavailable widgets can't be added.
        check(WidgetConfigurationManager.makeInstance(.weather) == nil, "weather can't be added")
        check(WidgetConfigurationManager.makeInstance(.fans) == nil, "fan speed can't be added")
        check(WidgetConfigurationManager.makeInstance(.cpu, size: .large)?.size == .small, "unsupported size falls back to default")
        // Option defaults.
        let clock = WidgetInstance(kind: .digitalClock, size: .wide)
        let definition = WidgetRegistry.definition(.digitalClock)!
        check(WidgetConfigurationManager.value("hour24", of: clock, in: definition) == .bool(false), "option default")
        var changed = clock
        WidgetConfigurationManager.set(.bool(true), for: "hour24", on: &changed)
        check(WidgetConfigurationManager.value("hour24", of: changed, in: definition) == .bool(true), "option set")
    }

    private static func persistence() {
        var config = HomeConfiguration.default
        for starter in HomePresets.starters { config.layouts.append(starter.make()) }
        config.layouts[1].theme.accent = StoredColor(red: 0.1, green: 0.2, blue: 0.3)
        config.layouts[1].widgets[0].options["label"] = .string("Tokyo")
        LayoutPersistenceManager.save(config)
        check(LayoutPersistenceManager.load() == config, "save and load round-trip every starter")

        // A damaged file is kept aside and the default is used.
        try? Data("{ not json".utf8).write(to: LayoutPersistenceManager.fileURL)
        check(LayoutPersistenceManager.load() == nil, "unreadable file is not used")
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: LayoutPersistenceManager.folder.path)) ?? []
        check(kept.contains { $0.hasPrefix("home-screen.unreadable-") }, "unreadable file kept aside")
        try? FileManager.default.removeItem(at: LayoutPersistenceManager.fileURL)
    }

    private static func editing() {
        let manager = HomeLayoutManager()
        check(manager.live.name == "FOXNOTCH" && manager.live.widgets.map(\.kind) == HomePresets.foxnotchDefault().widgets.map(\.kind),
              "fresh install shows the default")
        let original = manager.saved
        manager.coalesceInterval = 0

        manager.beginEditing()
        let added = manager.add(.analogClock)
        check(added == nil, "no room in the full default layout: not added")
        manager.setCanvasHeight(220)
        // Compared widget by widget: sorting by width left equal widths in random order.
        check(manager.rects(of: manager.editingLayout).mapValues(\.size) == manager.rects(of: original.active).mapValues(\.size),
              "taller canvas keeps widget sizes")
        let added2 = manager.add(.analogClock)
        check(added2 != nil && manager.editingLayout.widgets.last?.id == added2, "added on top, once there is room")
        check(manager.live == original.active, "island keeps the saved layout while editing")
        check(manager.hasUnsavedChanges, "draft has changes")
        manager.discard()
        check(manager.saved == original && !manager.isEditing, "cancel restores")

        manager.beginEditing()
        manager.setCanvasHeight(220)
        let ids = manager.editingLayout.widgets.map(\.id)
        var rects = manager.rects(of: manager.editingLayout)
        let clock = ids[0]
        // Move into empty space below: goes exactly there.
        let moved = manager.setRect(clock, to: CGRect(x: 40, y: 150, width: rects[clock]!.width, height: rects[clock]!.height))
        check(moved?.origin == CGPoint(x: 40, y: 150), "move to empty space")
        rects = manager.rects(of: manager.editingLayout)
        check(abs(rects[clock]!.minX - 40) < 0.5 && abs(rects[clock]!.minY - 150) < 0.5, "position stored")
        let others = rects.filter { $0.key != clock }.map(\.value)
        check(!HomeCanvas.conflicts(rects[clock]!, with: others, spacing: 8), "no overlap after move")
        // Moving one widget leaves the others where they were.
        let before = rects.filter { $0.key != clock }
        manager.setRect(clock, to: rects[clock]!.offsetBy(dx: 100, dy: 0))
        let after = manager.rects(of: manager.editingLayout).filter { $0.key != clock }
        check(before == after, "other widgets don't move")
        // Dropping onto another widget moves it to the nearest free spot.
        let fox = ids[3]
        let onFox = manager.setRect(clock, to: rects[fox]!)
        check(onFox != nil && !HomeCanvas.conflicts(onFox!, with: manager.rects(of: manager.editingLayout).filter { $0.key != clock }.map(\.value), spacing: 8), "drop on a widget resolves overlap")
        // Outside the canvas: kept inside.
        let outside = manager.setRect(clock, to: CGRect(x: 2000, y: -300, width: 186, height: 66))
        check(outside.map { CGRect(origin: .zero, size: manager.canvasSize).contains($0) } == true, "can't leave the canvas")
        // Resize: larger works where there is room, minimum is enforced.
        let small = manager.setRect(clock, to: CGRect(x: 0, y: 150, width: 5, height: 5))
        let minimum = WidgetRegistry.minSize(for: .digitalClock)
        check(small?.size == minimum, "minimum size enforced")
        let bigger = manager.setRect(clock, to: CGRect(x: 0, y: 150, width: 300, height: 70))
        check(bigger?.size == CGSize(width: 300, height: 70), "resize")

        // Overlap allowed: exact placement and layer order.
        manager.editingLayout.overlapAllowed = true
        let target = manager.rects(of: manager.editingLayout)[fox]!
        let stacked = manager.setRect(clock, to: target)
        check(stacked == target, "overlap allowed: placed on top")
        manager.moveLayer(clock, .back)
        check(manager.editingLayout.widgets.first?.id == clock, "send to back")
        manager.moveLayer(clock, .forward)
        check(manager.editingLayout.widgets[1].id == clock, "bring forward")
        manager.moveLayer(clock, .front)
        check(manager.editingLayout.widgets.last?.id == clock, "bring to front")
        manager.moveLayer(clock, .backward)
        check(manager.editingLayout.widgets[manager.editingLayout.widgets.count - 2].id == clock, "send backward")

        // Undo and redo.
        let beforeUndo = manager.editing
        manager.remove(clock)
        check(!manager.editingLayout.widgets.contains { $0.id == clock }, "remove")
        manager.undo()
        check(manager.editing == beforeUndo, "undo brings it back")
        manager.redo()
        check(!manager.editingLayout.widgets.contains { $0.id == clock }, "redo removes it again")
        manager.undo()
        for _ in 0..<50 where manager.canUndo { manager.undo() }
        check(manager.editing == original, "undo all the way back to the saved layout")
        check(manager.canRedo, "redo available after undo")
        manager.redo()
        manager.setRect(ids[1], to: .zero)
        check(!manager.canRedo, "a new change clears redo")

        // Coalescing: rapid changes are one undo step.
        manager.revert()
        manager.coalesceInterval = 10
        for value in stride(from: 100.0, through: 200.0, by: 10) { manager.editingLayout.canvasHeight = value }
        manager.undo()
        check(manager.editingLayout.resolvedCanvasHeight == original.active.resolvedCanvasHeight, "slider drag is one undo step")
        manager.coalesceInterval = 0

        // Tidy up keeps every widget, sizes and no overlaps.
        manager.revert()
        manager.setCanvasHeight(220)
        manager.editingLayout.overlapAllowed = true
        for id in ids { manager.setRect(id, to: CGRect(x: 10, y: 10, width: 120, height: 60)) }
        manager.editingLayout.overlapAllowed = false
        manager.tidyUp()
        let tidied = manager.rects(of: manager.editingLayout)
        let clash = tidied.contains { item in HomeCanvas.conflicts(item.value, with: tidied.filter { $0.key != item.key }.map(\.value), spacing: 7.5) }
        check(!clash && tidied.count == ids.count, "tidy up removes overlaps")

        // Layouts.
        manager.revert()
        let originalName = manager.editingLayout.name
        manager.duplicateLayout()
        check(manager.editing.layouts.count == 2 && manager.editingLayout.name == "\(originalName) copy", "duplicate")
        let firstIDs = Set(manager.editing.layouts[0].widgets.map(\.id))
        check(manager.editingLayout.widgets.allSatisfy { !firstIDs.contains($0.id) }, "duplicate gets new widget ids")
        check(manager.editingLayout.widgets.map(\.frame) == manager.editing.layouts[0].widgets.map(\.frame), "duplicate keeps positions")
        manager.addLayout(from: HomePresets.starters[1])
        manager.addLayout(from: HomePresets.starters[1])
        check(manager.editingLayout.name == "Minimal 2", "names stay unique")
        manager.renameLayout("  Desk  ")
        check(manager.editingLayout.name == "Desk", "rename trims")
        manager.renameLayout("   ")
        check(manager.editingLayout.name == "Desk", "empty rename ignored")
        manager.editingLayout.overlapAllowed = true
        manager.setRect(manager.editingLayout.widgets[0].id, to: CGRect(x: 33, y: 7, width: 150, height: 61))
        let exactFrames = manager.editingLayout.widgets.map(\.frame)
        manager.resetLayoutToDefault()
        check(manager.editingLayout.name == "Desk" && manager.editingLayout.widgets.count == HomePresets.foxnotchDefault().widgets.count,
              "reset keeps the name, restores widgets")
        manager.undo()
        check(manager.editingLayout.widgets.map(\.frame) == exactFrames, "undo reset")
        manager.save()
        check(!manager.hasUnsavedChanges && manager.saved.layouts.count == 4, "save")
        manager.discard()

        let reloaded = HomeLayoutManager()
        check(reloaded.saved == manager.saved, "saved layouts survive a restart")
        check(reloaded.saved.active.widgets.map(\.frame) == exactFrames, "exact positions survive a restart")

        // The last layout can't be deleted.
        manager.beginEditing()
        while manager.canDeleteLayout { manager.deleteLayout() }
        manager.deleteLayout()
        check(manager.editing.layouts.count == 1, "last layout kept")
        manager.discard()

        manager.activate(manager.saved.layouts[1].id)
        check(HomeLayoutManager().saved.activeID == manager.saved.layouts[1].id, "switching layouts persists")
    }

    /// The island changing size: wide island, shorter canvas.
    private static func canvasChanges() {
        let manager = HomeLayoutManager()
        manager.beginEditing()
        manager.resetLayoutToDefault()
        let standard = manager.rects(of: manager.editingLayout)
        manager.editingLayout.width = .wide
        let wide = manager.rects(of: manager.editingLayout)
        let canvas = manager.canvasSize
        check(canvas.width == 700, "wide canvas")
        check(standard.allSatisfy { id, rect in abs(wide[id]!.minX / 700 - rect.minX / 580) < 0.01 }, "positions stay proportional")
        let order = { (rects: [UUID: CGRect]) in rects.sorted { ($0.value.minY, $0.value.minX) < ($1.value.minY, $1.value.minX) }.map(\.key) }
        check(order(standard) == order(wide), "arrangement kept when the island widens")
        manager.editingLayout.canvasHeight = 70
        let short = manager.rects(of: manager.editingLayout)
        check(short.values.allSatisfy { $0.minY >= 0 && $0.maxY <= 70.5 && $0.maxX <= 700.5 }, "widgets stay inside a shorter canvas")
        check(manager.editingLayout.widgets.allSatisfy { w in
            let minimum = WidgetRegistry.minSize(for: w.kind)
            return short[w.id]!.width >= min(minimum.width, 700) - 0.5 && short[w.id]!.height >= min(minimum.height, 70) - 0.5
        }, "minimum sizes respected on a shorter canvas")
        manager.editingLayout.canvasHeight = 140
        check(manager.rects(of: manager.editingLayout) == wide, "restoring the height restores the layout")
        manager.discard()
    }

    private static func islandIntegration() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "FoxNotchHomeTest") ?? .standard)
        let registry = FeatureRegistry(settings: settings)
        let home = HomeFeature(sources: HomeSources())
        let other = DummyFeature()
        registry.register(home)
        registry.register(other)
        let controller = IslandController(registry: registry, settings: settings)
        registry.debugMarkActive(host: controller)
        home.activate(host: controller)

        controller.toggle()
        check(controller.selectedFeature == .home, "island opens on Home when nothing is going on")
        controller.collapse()

        // Collapsed items: an ambient activity, not in the activity selector.
        home.layouts.beginEditing()
        home.layouts.editingLayout.collapsedLeading = .time
        home.layouts.save()
        home.layouts.discard()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        check(controller.liveActivities[.home]?.isAmbient == true, "collapsed items shown as ambient")
        check(controller.activeActivities.isEmpty, "ambient items aren't activities")
        check(controller.mode == .live(.home), "collapsed island shows the items")

        // A real activity takes over, and the island opens on it.
        controller.setLiveActivity(LiveActivity(priority: 1, leadingWidth: 40, trailingWidth: 40, leading: AnyView(EmptyView()), trailing: AnyView(EmptyView())), for: other.id)
        check(controller.topLiveActivity?.id == other.id, "real activity beats home items")
        controller.toggle()
        check(controller.selectedFeature == other.id, "island opens on the activity")
        // Choosing Home while an activity runs must not make the home items
        // outrank the activity.
        controller.select(.home)
        controller.collapse()
        check(controller.topLiveActivity?.id == other.id, "selecting Home doesn't hide the activity")
        controller.toggle()
        controller.select(other.id)
        // The activity ends: back to Home, customisation unchanged.
        let before = home.layouts.saved
        controller.setLiveActivity(nil, for: other.id)
        check(controller.selectedFeature == .home, "returns to Home when the activity ends")
        check(home.layouts.saved == before, "customisation kept")
        controller.collapse()
        check(controller.mode == .live(.home), "collapsed island back to the home items")

        // Island size follows the layout.
        controller.toggle()
        let standard = controller.layout.size
        home.layouts.beginEditing()
        home.layouts.editingLayout.width = .wide
        home.layouts.editingLayout.canvasHeight = 220
        home.layouts.save()
        let wide = controller.layout.size
        check(wide.width > standard.width && wide.height > standard.height, "island grows with the layout")
        check(wide.width <= IslandController.canvasSize.width - 80 && wide.height < IslandController.canvasSize.height, "island stays inside its canvas")
        home.deactivate()
        check(controller.liveActivities[.home] == nil, "switching Home off removes its items")
        UserDefaults().removePersistentDomain(forName: "FoxNotchHomeTest")
    }

    private static func dataHub() {
        let hub = HomeDataHub(sources: HomeSources())
        hub.demand("a", needs: [.cpu], interval: 2)
        hub.demand("b", needs: [.power], interval: 5)
        check(hub.debugActiveNeeds == [.cpu, .power], "needs are combined")
        hub.release("a")
        check(hub.debugActiveNeeds == [.power], "released needs stop")
        hub.stopAll()
        check(hub.debugActiveNeeds.isEmpty, "nothing measured when nothing is visible")
        hub.debugTakeReadings([.cpu, .memory, .power, .network, .thermal, .storage, .gpu], count: 2, every: 0.3)
        check(hub.cpu != nil && hub.memory != nil && hub.network != nil && hub.thermal != nil && hub.storage != nil, "real readings arrive")
        if let cpu = hub.cpu { check((0...1).contains(cpu.total), "cpu in range") }
    }
}

private final class DummyFeature: IslandFeature {
    let id = FeatureID("selftest-dummy")
    let title = "Dummy"
    let symbolName = "circle"
    let summary = ""
    let expandedContentHeight: CGFloat = 100
    func activate(host: IslandHost) {}
    func deactivate() {}
    func makeExpandedView() -> AnyView { AnyView(EmptyView()) }
}
#endif
