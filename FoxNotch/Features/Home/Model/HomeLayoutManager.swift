import AppKit
import Foundation
import Observation
import SwiftUI

/// Where a widget sits in the grid, in cells.
struct GridRect: Equatable {
    var column: Int
    var row: Int
    var columns: Int
    var rows: Int
}

/// Places widgets in order, each at the first free spot that fits it
/// (left to right, top to bottom). Widgets that don't fit anywhere are
/// reported, so the editor can say so instead of silently dropping them.
enum HomeGridPacker {
    struct Result: Equatable {
        var placements: [UUID: GridRect]
        var overflow: [UUID]
        /// Columns actually used (for alignment).
        var usedColumns: Int
    }

    static func pack(_ widgets: [WidgetInstance], columns: Int, rows: Int) -> Result {
        var occupied = Array(repeating: Array(repeating: false, count: columns), count: rows)
        var placements: [UUID: GridRect] = [:]
        var overflow: [UUID] = []
        var usedColumns = 0

        for widget in widgets {
            let span = widget.size.span
            var placed = false
            search: for row in 0..<rows where row + span.rows <= rows {
                for column in 0..<columns where column + span.columns <= columns {
                    let free = (row..<row + span.rows).allSatisfy { r in
                        (column..<column + span.columns).allSatisfy { !occupied[r][$0] }
                    }
                    guard free else { continue }
                    for r in row..<row + span.rows {
                        for c in column..<column + span.columns { occupied[r][c] = true }
                    }
                    placements[widget.id] = GridRect(column: column, row: row, columns: span.columns, rows: span.rows)
                    usedColumns = max(usedColumns, column + span.columns)
                    placed = true
                    break search
                }
            }
            if !placed { overflow.append(widget.id) }
        }
        return Result(placements: placements, overflow: overflow, usedColumns: usedColumns)
    }
}

/// Starter themes. Applying one only fills in the theme's fields; the user
/// can change any of them afterwards.
enum ThemeManager {
    struct Starter: Identifiable {
        var name: String
        var theme: HomeTheme
        var id: String { name }
    }

    static let starters: [Starter] = [
        Starter(name: "FOXNOTCH", theme: HomeTheme()),
        Starter(name: "Midnight", theme: {
            var t = HomeTheme()
            t.background = .gradient
            t.gradientStart = StoredColor(red: 0.04, green: 0.08, blue: 0.2)
            t.gradientEnd = StoredColor(red: 0.01, green: 0.01, blue: 0.04)
            t.accent = StoredColor(red: 0.38, green: 0.76, blue: 1)
            t.widgetStyle = .glass
            t.glowIntensity = 0.7
            return t
        }()),
        Starter(name: "Aurora", theme: {
            var t = HomeTheme()
            t.background = .gradient
            t.gradientStart = StoredColor(red: 0.3, green: 0.1, blue: 0.5)
            t.gradientEnd = StoredColor(red: 0.02, green: 0.25, blue: 0.3)
            t.gradientAngle = 135
            t.accent = StoredColor(red: 0.45, green: 0.95, blue: 0.75)
            t.widgetStyle = .glass
            t.widgetOpacity = 0.1
            t.ambientIntensity = 0.5
            return t
        }()),
        Starter(name: "Graphite", theme: {
            var t = HomeTheme()
            t.background = .color
            t.backgroundColor = StoredColor(red: 0.1, green: 0.1, blue: 0.11)
            t.accent = StoredColor(red: 0.9, green: 0.9, blue: 0.92)
            t.widgetStyle = .outline
            t.fontDesign = .standard
            t.cornerRadius = 8
            t.glowIntensity = 0.3
            return t
        }()),
        Starter(name: "Sunset", theme: {
            var t = HomeTheme()
            t.background = .gradient
            t.gradientStart = StoredColor(red: 0.55, green: 0.15, blue: 0.3)
            t.gradientEnd = StoredColor(red: 0.2, green: 0.05, blue: 0.15)
            t.accent = StoredColor(red: 1, green: 0.68, blue: 0.35)
            t.widgetStyle = .solid
            t.widgetOpacity = 0.18
            t.cornerRadius = 18
            return t
        }()),
        Starter(name: "Terminal", theme: {
            var t = HomeTheme()
            t.accent = StoredColor(red: 0.35, green: 0.95, blue: 0.5)
            t.fontDesign = .monospaced
            t.widgetStyle = .outline
            t.cornerRadius = 4
            t.glowIntensity = 0.4
            return t
        }()),
    ]
}

/// Starter layouts. Starting points only: each becomes an ordinary layout
/// the user can change, rename or delete.
enum HomePresets {
    struct Starter: Identifiable {
        var name: String
        /// Described on the 6-column grid of the size presets; `make()`
        /// turns that into free positions.
        var build: () -> HomeLayout
        var id: String { name }

        func make() -> HomeLayout { build().migrated() }
    }

    private static func w(_ kind: WidgetKind, _ size: WidgetSize, _ options: [String: WidgetOptionValue] = [:]) -> WidgetInstance {
        WidgetInstance(kind: kind, size: size, options: options)
    }

    static func foxnotchDefault() -> HomeLayout {
        HomeLayout(name: "FOXNOTCH", columns: 6, rows: 2, widgets: [
            w(.digitalClock, .wide), w(.date, .small), w(.battery, .small), w(.fox, .medium),
            w(.calendar, .wide), w(.cpu, .small), w(.memory, .small),
        ]).migrated()
    }

    static let starters: [Starter] = [
        Starter(name: "FOXNOTCH") { foxnotchDefault() },
        Starter(name: "Minimal") {
            HomeLayout(name: "Minimal", columns: 4, rows: 1, density: .spacious, widgets: [
                w(.digitalClock, .wide), w(.date, .small), w(.fox, .small),
            ])
        },
        Starter(name: "Productivity") {
            HomeLayout(name: "Productivity", columns: 6, rows: 2, widgets: [
                w(.calendar, .large, ["count": .int(3)]), w(.greeting, .wide), w(.battery, .small),
                w(.digitalClock, .wide), w(.analogClock, .small, ["timeZone": .string("Europe/London"), "label": .string("London")]),
            ])
        },
        Starter(name: "System Monitor") {
            HomeLayout(name: "System Monitor", columns: 6, rows: 2, density: .compact, widgets: [
                w(.cpu, .wide, ["style": .string("graph")]), w(.gpu, .small), w(.memory, .small), w(.temperature, .small), w(.battery, .small),
                w(.network, .wide), w(.storage, .small), w(.wifi, .small), w(.digitalClock, .wide),
            ])
        },
        Starter(name: "Music Lover") {
            var layout = HomeLayout(name: "Music Lover", columns: 6, rows: 2, widgets: [
                w(.music, .large), w(.fox, .medium), w(.digitalClock, .small), w(.battery, .small),
            ])
            layout.theme = ThemeManager.starters.first { $0.name == "Sunset" }?.theme ?? HomeTheme()
            return layout
        },
        Starter(name: "Personal Dashboard") {
            var layout = HomeLayout(name: "Personal Dashboard", columns: 6, rows: 2, widgets: [
                w(.greeting, .wide), w(.analogClock, .medium), w(.calendar, .medium),
                w(.date, .small), w(.battery, .small),
            ])
            layout.theme = ThemeManager.starters.first { $0.name == "Aurora" }?.theme ?? HomeTheme()
            return layout
        },
    ]
}

/// Reads and writes the home screen configuration and wallpaper copies in
/// FOXNOTCH's Application Support folder. Local only.
enum LayoutPersistenceManager {
    #if DEBUG
    /// Tests and snapshots use a scratch folder, never the user's layouts.
    nonisolated(unsafe) static var debugFolder: URL?
    static var folder: URL { debugFolder ?? AppIdentity.supportDirectory.appending(path: "HomeScreen") }
    #else
    static var folder: URL { AppIdentity.supportDirectory.appending(path: "HomeScreen") }
    #endif
    static var fileURL: URL { folder.appending(path: "home-screen.json") }
    static var wallpapersFolder: URL { folder.appending(path: "Wallpapers") }

    static func load() -> HomeConfiguration? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        do {
            var config = try JSONDecoder().decode(HomeConfiguration.self, from: data)
            guard !config.layouts.isEmpty else { return nil }
            // Older layouts are converted in memory, never reset; the file
            // is rewritten in the new form on the next Save.
            config.layouts = config.layouts.map { $0.migrated() }
            if config.version < 3 {
                for index in config.layouts.indices {
                    config.layouts[index].theme = config.layouts[index].theme.migratedToVersion3()
                }
            }
            config.version = HomeConfiguration.currentVersion
            if !config.layouts.contains(where: { $0.id == config.activeID }) { config.activeID = config.layouts[0].id }
            return config
        } catch {
            // Keep the unreadable file for inspection instead of overwriting
            // the user's work silently.
            let backup = folder.appending(path: "home-screen.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            Log.app.error("Home screen layout unreadable, kept a copy: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func save(_ config: HomeConfiguration) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: fileURL, options: .atomic)
        } catch {
            Log.app.error("Couldn't save the home screen: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Copies a chosen image into the wallpapers folder; returns its name.
    static func importWallpaper(from url: URL) -> String? {
        do {
            try FileManager.default.createDirectory(at: wallpapersFolder, withIntermediateDirectories: true)
            let name = UUID().uuidString + "." + (url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased())
            try FileManager.default.copyItem(at: url, to: wallpapersFolder.appending(path: name))
            return name
        } catch {
            Log.app.error("Couldn't import wallpaper: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Removes wallpaper copies no layout uses any more.
    static func pruneWallpapers(keeping config: HomeConfiguration) {
        let used = Set(config.layouts.compactMap(\.theme.wallpaper))
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: wallpapersFolder.path) else { return }
        for file in files where !used.contains(file) {
            try? FileManager.default.removeItem(at: wallpapersFolder.appending(path: file))
        }
    }

    private static var imageCache: [String: NSImage] = [:]

    @MainActor
    static func wallpaper(named name: String?) -> NSImage? {
        guard let name else { return nil }
        if let cached = imageCache[name] { return cached }
        let image = NSImage(contentsOf: wallpapersFolder.appending(path: name))
        imageCache[name] = image
        return image
    }
}

/// The home screen's state: the saved configuration, and while the editor
/// is open, a draft that only replaces it on Save, with undo and redo.
@MainActor
@Observable
final class HomeLayoutManager {
    private(set) var saved: HomeConfiguration
    /// Changes in the editor; nil when not editing.
    private(set) var draft: HomeConfiguration?
    private(set) var undoStack: [HomeConfiguration] = []
    private(set) var redoStack: [HomeConfiguration] = []
    @ObservationIgnored private var lastChange: Date = .distantPast
    /// Changes closer together than this (a slider being dragged, typing)
    /// are one undo step.
    @ObservationIgnored var coalesceInterval: TimeInterval = 0.6
    static let undoLimit = 100

    init() {
        saved = LayoutPersistenceManager.load() ?? .default
    }

    #if DEBUG
    /// Snapshots: shows a layout without saving it.
    func debugShow(_ layout: HomeLayout) {
        let layout = layout.migrated()
        saved = HomeConfiguration(layouts: [layout], activeID: layout.id)
        draft = nil
    }
    #endif

    var isEditing: Bool { draft != nil }
    var hasUnsavedChanges: Bool { draft.map { $0 != saved } ?? false }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// What the island shows: always the saved layout.
    var live: HomeLayout { saved.active }

    /// What the editor shows and changes. Every change is undoable.
    var editing: HomeConfiguration {
        get { draft ?? saved }
        set {
            let current = draft ?? saved
            guard newValue != current else { return }
            let now = Date()
            if now.timeIntervalSince(lastChange) > coalesceInterval || undoStack.isEmpty {
                undoStack.append(current)
                if undoStack.count > Self.undoLimit { undoStack.removeFirst() }
            }
            lastChange = now
            redoStack.removeAll()
            draft = newValue
        }
    }

    var editingLayout: HomeLayout {
        get { editing.active }
        set { editing.active = newValue }
    }

    var canvasSize: CGSize { HomeCanvas.size(for: editingLayout) }

    // MARK: Editing session

    func beginEditing() {
        if draft == nil { draft = saved }
    }

    func save() {
        guard let draft else { return }
        saved = draft
        LayoutPersistenceManager.save(saved)
        LayoutPersistenceManager.pruneWallpapers(keeping: saved)
    }

    /// Ends editing and drops the draft (Cancel / Don't Save).
    func discard() {
        draft = nil
        clearHistory()
    }

    /// Back to the saved layouts without leaving the editor.
    func revert() {
        guard draft != nil else { return }
        draft = saved
        clearHistory()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(draft ?? saved)
        draft = previous
        lastChange = .distantPast
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(draft ?? saved)
        draft = next
        lastChange = .distantPast
    }

    /// Ends the current undo step, so the next change starts a new one.
    func breakUndoCoalescing() {
        lastChange = .distantPast
    }

    private func clearHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
        lastChange = .distantPast
    }

    /// Switches the island to another saved layout right away (from the
    /// island's own menu, outside the editor).
    func activate(_ id: UUID) {
        guard saved.layouts.contains(where: { $0.id == id }) else { return }
        saved.activeID = id
        LayoutPersistenceManager.save(saved)
    }

    // MARK: Widgets (on the draft)

    /// Where each widget is drawn, in canvas points.
    func rects(of layout: HomeLayout) -> [UUID: CGRect] {
        let canvas = HomeCanvas.size(for: layout)
        return Dictionary(uniqueKeysWithValues: layout.widgets.map { widget in
            (widget.id, HomeCanvas.fit(widget.frame?.rect(in: canvas) ?? .zero,
                                       minimum: WidgetRegistry.minSize(for: widget.kind), in: canvas))
        })
    }

    /// Adds a widget at its default size near `point` (canvas points), or
    /// at the first free spot. Nil when it can't be added: unavailable, or
    /// no room while overlap is off.
    @discardableResult
    func add(_ kind: WidgetKind, near point: CGPoint? = nil) -> UUID? {
        guard var widget = WidgetConfigurationManager.makeInstance(kind) else { return nil }
        let layout = editingLayout
        let canvas = HomeCanvas.size(for: layout)
        let others = Array(rects(of: layout).values)
        let sizes = [HomeCanvas.points(for: widget.size), WidgetRegistry.minSize(for: kind)]
        var spot: CGRect?
        for size in sizes where spot == nil {
            spot = HomeCanvas.place(size, near: point, avoiding: others, spacing: layout.spacing,
                                    allowsOverlap: layout.overlapAllowed, in: canvas)
        }
        guard let spot else { return nil }
        widget.frame = WidgetFrame(spot, in: canvas)
        editingLayout.widgets.append(widget)
        breakUndoCoalescing()
        return widget.id
    }

    func remove(_ id: UUID) {
        breakUndoCoalescing()
        editingLayout.widgets.removeAll { $0.id == id }
    }

    /// Moves or resizes a widget to `rect` (canvas points). Kept inside the
    /// canvas and at least the widget's minimum size; with overlap off it
    /// goes to the nearest free spot, or stays where it was if there is
    /// none. Returns where it ended up.
    @discardableResult
    func setRect(_ id: UUID, to rect: CGRect, coalesce: Bool = false) -> CGRect? {
        let layout = editingLayout
        guard let index = layout.widgets.firstIndex(where: { $0.id == id }) else { return nil }
        let canvas = HomeCanvas.size(for: layout)
        var all = rects(of: layout)
        let current = all.removeValue(forKey: id)
        var target = HomeCanvas.fit(rect, minimum: WidgetRegistry.minSize(for: layout.widgets[index].kind), in: canvas)
        if !layout.overlapAllowed {
            guard let free = HomeCanvas.nearestFree(for: target, avoiding: Array(all.values), spacing: layout.spacing, in: canvas) else {
                return current
            }
            target = free
        }
        if !coalesce { breakUndoCoalescing() }
        editingLayout.widgets[index].frame = WidgetFrame(target, in: canvas)
        if !coalesce { breakUndoCoalescing() }
        return target
    }

    func update(_ widget: WidgetInstance) {
        guard let index = editingLayout.widgets.firstIndex(where: { $0.id == widget.id }) else { return }
        editingLayout.widgets[index] = widget
    }

    // MARK: Layers

    enum LayerMove { case forward, backward, front, back }

    func moveLayer(_ id: UUID, _ move: LayerMove) {
        var widgets = editingLayout.widgets
        guard let index = widgets.firstIndex(where: { $0.id == id }) else { return }
        let widget = widgets.remove(at: index)
        let destination = switch move {
        case .forward: min(widgets.count, index + 1)
        case .backward: max(0, index - 1)
        case .front: widgets.count
        case .back: 0
        }
        widgets.insert(widget, at: destination)
        breakUndoCoalescing()
        editingLayout.widgets = widgets
    }

    /// Changes the canvas height. Widgets keep their size and place when
    /// that still fits (a taller canvas adds room below); if the canvas
    /// gets too short for them, the arrangement shrinks proportionally.
    func setCanvasHeight(_ height: Double) {
        var layout = editingLayout
        let old = HomeCanvas.size(for: layout)
        let newHeight = min(HomeLayout.heightRange.upperBound, max(HomeLayout.heightRange.lowerBound, height.rounded()))
        guard newHeight != old.height else { return }
        let all = rects(of: layout)
        let bottom = all.values.map(\.maxY).max() ?? 0
        layout.canvasHeight = newHeight
        if bottom <= newHeight {
            let canvas = CGSize(width: old.width, height: newHeight)
            for index in layout.widgets.indices {
                if let rect = all[layout.widgets[index].id] {
                    layout.widgets[index].frame = WidgetFrame(rect, in: canvas)
                }
            }
        }
        editingLayout = layout
    }

    /// Tidy Up: packs widgets with the layout's spacing, keeping sizes and
    /// reading order, then aligns them.
    func tidyUp() {
        var layout = editingLayout
        let canvas = HomeCanvas.size(for: layout)
        let all = rects(of: layout)
        let current = layout.widgets.map { all[$0.id] ?? .zero }
        let tidied = HomeCanvas.tidy(current, spacing: layout.spacing, alignment: layout.alignment, in: canvas)
        for index in layout.widgets.indices {
            layout.widgets[index].frame = WidgetFrame(tidied[index], in: canvas)
        }
        breakUndoCoalescing()
        editingLayout = layout
    }

    // MARK: Layouts (on the draft)

    func selectLayout(_ id: UUID) {
        breakUndoCoalescing()
        editing.activeID = id
    }

    @discardableResult
    func addLayout(from starter: HomePresets.Starter) -> UUID {
        var layout = starter.make()
        layout.id = UUID()
        layout.name = uniqueName(layout.name)
        breakUndoCoalescing()
        var config = editing
        config.layouts.append(layout)
        config.activeID = layout.id
        editing = config
        return layout.id
    }

    func duplicateLayout() {
        var copy = editingLayout
        copy.id = UUID()
        copy.name = uniqueName(copy.name + " copy")
        for index in copy.widgets.indices { copy.widgets[index].id = UUID() }
        breakUndoCoalescing()
        var config = editing
        config.layouts.append(copy)
        config.activeID = copy.id
        editing = config
    }

    func renameLayout(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        breakUndoCoalescing()
        editingLayout.name = trimmed
    }

    /// The last layout can't be deleted: there is always a home screen.
    var canDeleteLayout: Bool { editing.layouts.count > 1 }

    func deleteLayout() {
        guard canDeleteLayout else { return }
        let id = editing.activeID
        breakUndoCoalescing()
        var config = editing
        config.layouts.removeAll { $0.id == id }
        config.activeID = config.layouts[0].id
        editing = config
    }

    /// Puts the FOXNOTCH default widgets, canvas and theme back into the
    /// current layout (its name is kept).
    func resetLayoutToDefault() {
        var fresh = HomePresets.foxnotchDefault()
        fresh.id = editingLayout.id
        fresh.name = editingLayout.name
        breakUndoCoalescing()
        editingLayout = fresh
    }

    private func uniqueName(_ base: String) -> String {
        let names = Set(editing.layouts.map(\.name))
        guard names.contains(base) else { return base }
        var number = 2
        while names.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}
