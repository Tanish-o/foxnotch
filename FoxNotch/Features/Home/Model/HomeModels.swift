import AppKit
import SwiftUI

// The home screen's saved data. Everything here is Codable and stored
// locally (LayoutPersistenceManager); nothing leaves the Mac.

/// Identifies a kind of widget. Raw values are stored in saved layouts:
/// never change an existing one.
struct WidgetKind: Hashable, Codable, RawRepresentable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
}

/// Widget size in grid cells.
enum WidgetSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small, wide, tall, medium, large

    var id: String { rawValue }

    var span: (columns: Int, rows: Int) {
        switch self {
        case .small: (1, 1)
        case .wide: (2, 1)
        case .tall: (1, 2)
        case .medium: (2, 2)
        case .large: (3, 2)
        }
    }

    var title: String {
        switch self {
        case .small: "Small (1×1)"
        case .wide: "Wide (2×1)"
        case .tall: "Tall (1×2)"
        case .medium: "Medium (2×2)"
        case .large: "Large (3×2)"
        }
    }
}

/// One stored option value of a widget.
enum WidgetOptionValue: Codable, Hashable, Sendable {
    case bool(Bool)
    case int(Int)
    case string(String)

    var boolValue: Bool? { if case .bool(let v) = self { v } else { nil } }
    var intValue: Int? { if case .int(let v) = self { v } else { nil } }
    var stringValue: String? { if case .string(let v) = self { v } else { nil } }
}

/// A widget's position and size as fractions of the home screen canvas
/// (0...1), so arrangements stay proportional when the canvas changes.
struct WidgetFrame: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    init(_ rect: CGRect, in canvas: CGSize) {
        self.init(x: rect.minX / canvas.width, y: rect.minY / canvas.height,
                  width: rect.width / canvas.width, height: rect.height / canvas.height)
    }

    func rect(in canvas: CGSize) -> CGRect {
        CGRect(x: x * canvas.width, y: y * canvas.height, width: width * canvas.width, height: height * canvas.height)
    }
}

/// A widget placed on a home screen, with its own options. The order of a
/// layout's widgets is their layer order: later widgets are drawn on top.
struct WidgetInstance: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var kind: WidgetKind
    /// The size preset it was created with (layouts saved before free
    /// positioning are placed from it; also the editor's quick sizes).
    var size: WidgetSize
    var options: [String: WidgetOptionValue] = [:]
    /// Where it sits on the canvas; nil only in layouts saved before free
    /// positioning (placed once on load, see `HomeLayout.migrated()`).
    var frame: WidgetFrame?
}

/// Small content shown either side of the notch while the island is
/// collapsed and nothing is going on.
enum CompactItem: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, time, date, battery, cpu, memory, network, temperature

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Nothing"
        case .time: "Time"
        case .date: "Date"
        case .battery: "Battery"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .network: "Network speed"
        case .temperature: "Battery temperature"
        }
    }
}

enum HomeDensity: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact, regular, spacious
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var rowHeight: CGFloat {
        switch self {
        case .compact: 54
        case .regular: 66
        case .spacious: 80
        }
    }

    var padding: CGFloat {
        switch self {
        case .compact: 7
        case .regular: 9
        case .spacious: 12
        }
    }
}

enum HomeAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case leading, center, trailing
    var id: String { rawValue }
    var title: String {
        switch self {
        case .leading: "Left"
        case .center: "Centre"
        case .trailing: "Right"
        }
    }
}

enum HomeWidth: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, wide
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// A colour stored as RGBA, so themes survive in JSON.
struct StoredColor: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent)
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

    static let black = StoredColor(red: 0, green: 0, blue: 0)
    static let purple = StoredColor(red: 0.616, green: 0.361, blue: 1.0)
}

enum HomeBackgroundKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, color, gradient, image
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "None"
        case .color: "Colour"
        case .gradient: "Gradient"
        case .image: "Image"
        }
    }
}

enum WidgetBackgroundStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// `plain` (shown as "None") draws no card: widgets sit directly on
    /// the island's black. The default.
    case glass, solid, outline, plain
    var id: String { rawValue }
    var title: String {
        switch self {
        case .plain: "None"
        default: rawValue.capitalized
        }
    }
}

/// Light or dark Liquid Glass (the `glass` widget style). System follows
/// the island's appearance (and stays dark on a custom background).
enum GlassAppearance: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, dark, light
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// The colour scheme forced on glass widgets; nil follows the island.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

enum HomeFontDesign: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, rounded, serif, monospaced
    var id: String { rawValue }
    var title: String { rawValue == "standard" ? "System" : rawValue.capitalized }

    var design: Font.Design {
        switch self {
        case .standard: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

/// How a home screen looks. Every field is the user's to change; starter
/// themes only fill these in.
struct HomeTheme: Codable, Hashable, Sendable {
    var background: HomeBackgroundKind = .none
    var backgroundColor = StoredColor(red: 0.07, green: 0.05, blue: 0.12)
    var gradientStart = StoredColor(red: 0.22, green: 0.08, blue: 0.42)
    var gradientEnd = StoredColor(red: 0.02, green: 0.02, blue: 0.06)
    /// Degrees; 90 is top to bottom.
    var gradientAngle: Double = 90
    /// File name inside the wallpapers folder (a copy the user chose).
    var wallpaper: String?
    /// Darkens the image or colour so widgets stay readable (0...0.8).
    var backgroundDim: Double = 0.3
    /// Widgets blend into the island's black by default (no card).
    var widgetStyle: WidgetBackgroundStyle = .plain
    /// Opacity of widget backgrounds (0...1).
    var widgetOpacity: Double = 0.07
    /// Liquid Glass appearance; nil (older files) is System.
    var glassAppearanceChoice: GlassAppearance?
    var accent = StoredColor.purple
    var fontDesign: HomeFontDesign = .rounded
    /// Multiplies text sizes (0.85...1.25).
    var fontScale: Double = 1
    var cornerRadius: Double = 14
    /// Island glow while the home screen is open (0...1).
    var glowIntensity: Double = 1
    /// Slowly drifting light behind the widgets (0 = off ... 1).
    var ambientIntensity: Double = 0
}

/// One saved home screen: widgets, canvas, look and collapsed content.
struct HomeLayout: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    /// Grid of layouts saved before free positioning; only used to place
    /// their widgets once (`migrated()`).
    var columns: Int = 6
    var rows: Int = 2
    /// Padding inside widgets.
    var density: HomeDensity = .regular
    /// Gap kept between widgets (snapping, placement, overlap check).
    var spacing: Double = 8
    /// Used by Tidy Up.
    var alignment: HomeAlignment = .center
    var width: HomeWidth = .standard
    var widgets: [WidgetInstance] = []
    var theme = HomeTheme()
    var collapsedLeading: CompactItem = .none
    var collapsedTrailing: CompactItem = .none
    /// Canvas height in points; nil in older layouts (derived from rows).
    var canvasHeight: Double?
    /// Widgets may be placed on top of each other (off by default).
    var allowsOverlap: Bool?
    /// Dragged widgets snap to edges and neighbours (on by default).
    var snaps: Bool?

    static let heightRange: ClosedRange<Double> = 70...320
    static let spacingRange: ClosedRange<Double> = 0...24

    /// Height a grid of `rows` used, for layouts saved before free positioning.
    static func gridHeight(rows: Int, density: HomeDensity, spacing: Double) -> Double {
        Double(rows) * density.rowHeight + Double(max(0, rows - 1)) * spacing
    }

    var resolvedCanvasHeight: Double {
        canvasHeight ?? Self.gridHeight(rows: rows, density: density, spacing: spacing)
    }

    var overlapAllowed: Bool {
        get { allowsOverlap ?? false }
        set { allowsOverlap = newValue }
    }

    var snapping: Bool {
        get { snaps ?? true }
        set { snaps = newValue }
    }
}

/// Everything the user saved: their layouts and which one is in use.
struct HomeConfiguration: Codable, Hashable, Sendable {
    /// 1: grid layouts. 2: free positioning (widget frames). 3: widgets
    /// borderless by default (`HomeTheme.migratedToVersion3()`).
    static let currentVersion = 3

    var version = HomeConfiguration.currentVersion
    var layouts: [HomeLayout]
    var activeID: UUID

    var active: HomeLayout {
        get { layouts.first { $0.id == activeID } ?? layouts[0] }
        set {
            if let index = layouts.firstIndex(where: { $0.id == newValue.id }) {
                layouts[index] = newValue
            }
        }
    }

    static var `default`: HomeConfiguration {
        let layout = HomePresets.foxnotchDefault()
        return HomeConfiguration(layouts: [layout], activeID: layout.id)
    }
}

extension HomeTheme {
    var glassAppearance: GlassAppearance {
        get { glassAppearanceChoice ?? .system }
        set { glassAppearanceChoice = newValue == .system ? nil : newValue }
    }

    /// The default theme before version 3, when widgets sat on a faint
    /// glass card by default.
    static var legacyDefault: HomeTheme {
        var theme = HomeTheme()
        theme.widgetStyle = .glass
        return theme
    }

    /// A theme nobody changed (exactly the old default) moves to the new
    /// borderless default; any customised theme is kept as it is.
    func migratedToVersion3() -> HomeTheme {
        guard self == Self.legacyDefault else { return self }
        var theme = self
        theme.widgetStyle = .plain
        return theme
    }
}
