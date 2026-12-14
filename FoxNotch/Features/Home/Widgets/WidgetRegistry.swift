import SwiftUI

extension WidgetKind {
    static let digitalClock = WidgetKind("digitalClock")
    static let analogClock = WidgetKind("analogClock")
    static let date = WidgetKind("date")
    static let greeting = WidgetKind("greeting")
    static let fox = WidgetKind("fox")
    static let calendar = WidgetKind("calendar")
    static let battery = WidgetKind("battery")
    static let wifi = WidgetKind("wifi")
    static let music = WidgetKind("music")
    static let weather = WidgetKind("weather")
    static let cpu = WidgetKind("cpu")
    static let gpu = WidgetKind("gpu")
    static let memory = WidgetKind("memory")
    static let temperature = WidgetKind("temperature")
    static let fans = WidgetKind("fans")
    static let network = WidgetKind("network")
    static let storage = WidgetKind("storage")
}

enum WidgetCategory: String, CaseIterable, Identifiable {
    case personal, information, system, apple
    var id: String { rawValue }
    var title: String {
        switch self {
        case .personal: "Personal"
        case .information: "Information"
        case .system: "System"
        case .apple: "Apple Widgets"
        }
    }
}

/// Data a widget reads; the home data hub measures only what the widgets
/// on screen need.
enum HomeDataNeed: Hashable {
    case cpu, gpu, memory, thermal, power, network, storage
}

/// A setting of one widget, described so the editor can show a control
/// for it without knowing the widget.
struct WidgetOption: Identifiable {
    enum Control {
        case toggle(default: Bool)
        case choice([(value: String, title: String)], default: String)
        case text(placeholder: String, default: String)
        case timeZone
        case number(range: ClosedRange<Int>, default: Int)
    }

    var key: String
    var title: String
    var control: Control
    var id: String { key }

    var defaultValue: WidgetOptionValue {
        switch control {
        case .toggle(let value): .bool(value)
        case .choice(_, let value): .string(value)
        case .text(_, let value): .string(value)
        case .timeZone: .string("")
        case .number(_, let value): .int(value)
        }
    }
}

enum WidgetAvailability {
    case available
    /// Shown in the library, greyed out, with the reason; can't be added.
    case unavailable(String)

    var isAvailable: Bool { if case .available = self { true } else { false } }
}

/// Everything the home screen knows about one kind of widget. To add a
/// widget: write its view, add a definition here. Nothing else changes.
struct WidgetDefinition: Identifiable {
    var kind: WidgetKind
    var title: String
    var summary: String
    var symbol: String
    var category: WidgetCategory
    var sizes: [WidgetSize]
    var defaultSize: WidgetSize
    var options: [WidgetOption] = []
    var needs: Set<HomeDataNeed> = []
    var availability: WidgetAvailability = .available
    var makeView: @MainActor (WidgetContext) -> AnyView

    var id: WidgetKind { kind }
}

/// What a widget view gets to draw itself.
struct WidgetContext {
    var instance: WidgetInstance
    var definition: WidgetDefinition
    var theme: HomeTheme
    var data: HomeDataHub
    /// Size of the widget's cell area in points.
    var frame: CGSize

    func bool(_ key: String) -> Bool { WidgetConfigurationManager.value(key, of: instance, in: definition).boolValue ?? false }
    func string(_ key: String) -> String { WidgetConfigurationManager.value(key, of: instance, in: definition).stringValue ?? "" }
    func int(_ key: String) -> Int { WidgetConfigurationManager.value(key, of: instance, in: definition).intValue ?? 0 }

    var accent: Color { theme.accent.color }
    func font(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size * theme.fontScale, weight: weight, design: theme.fontDesign.design)
    }
    /// Narrow widgets switch to their compact arrangement.
    var isCompact: Bool { frame.width < 110 }
}

/// All widget kinds FOXNOTCH offers, in library order.
@MainActor
enum WidgetRegistry {
    static func definition(_ kind: WidgetKind) -> WidgetDefinition? {
        all.first { $0.kind == kind }
    }

    /// The smallest a widget of this kind can be resized to.
    static func minSize(for kind: WidgetKind) -> CGSize {
        HomeCanvas.minSize(for: definition(kind)?.sizes ?? [.small])
    }

    static let all: [WidgetDefinition] = [
        // Personal
        WidgetDefinition(
            kind: .digitalClock, title: "Digital Clock", summary: "The time, here or in another time zone (world clock).",
            symbol: "clock.fill", category: .personal, sizes: [.small, .wide, .medium, .large], defaultSize: .wide,
            options: [
                WidgetOption(key: "hour24", title: "24-hour time", control: .toggle(default: false)),
                WidgetOption(key: "seconds", title: "Show seconds", control: .toggle(default: false)),
                WidgetOption(key: "timeZone", title: "Time zone", control: .timeZone),
                WidgetOption(key: "label", title: "Label", control: .text(placeholder: "e.g. Tokyo", default: "")),
            ],
            makeView: { AnyView(DigitalClockWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .analogClock, title: "Analog Clock", summary: "A clock face, here or in another time zone.",
            symbol: "clock", category: .personal, sizes: [.small, .tall, .medium], defaultSize: .small,
            options: [
                WidgetOption(key: "seconds", title: "Second hand", control: .toggle(default: false)),
                WidgetOption(key: "timeZone", title: "Time zone", control: .timeZone),
                WidgetOption(key: "label", title: "Label", control: .text(placeholder: "e.g. London", default: "")),
            ],
            makeView: { AnyView(AnalogClockWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .date, title: "Date", summary: "Today's day and date.",
            symbol: "calendar.day.timeline.left", category: .personal, sizes: [.small, .wide, .medium], defaultSize: .small,
            options: [
                WidgetOption(key: "style", title: "Style", control: .choice([("day", "Day and date"), ("full", "Full date"), ("numeric", "Numeric")], default: "day")),
            ],
            makeView: { AnyView(DateWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .greeting, title: "Greeting", summary: "Good morning, afternoon or evening.",
            symbol: "hand.wave.fill", category: .personal, sizes: [.wide, .large], defaultSize: .wide,
            options: [
                WidgetOption(key: "name", title: "Your name", control: .text(placeholder: "Optional", default: "")),
                WidgetOption(key: "showDate", title: "Show the date", control: .toggle(default: true)),
            ],
            makeView: { AnyView(GreetingWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .fox, title: "FOX", summary: "The FOXNOTCH fox, resting in its own corner of the home screen.",
            symbol: "pawprint.fill", category: .personal, sizes: [.small, .wide, .medium], defaultSize: .small,
            options: [
                WidgetOption(key: "sleepy", title: "Let it doze", control: .toggle(default: false)),
            ],
            makeView: { AnyView(FoxWidget(context: $0)) }
        ),

        // Information
        WidgetDefinition(
            kind: .calendar, title: "Calendar", summary: "Your next events, from the calendars on this Mac (Calendar feature).",
            symbol: "calendar", category: .information, sizes: [.wide, .medium, .large], defaultSize: .wide,
            options: [
                WidgetOption(key: "count", title: "Events", control: .number(range: 1...4, default: 2)),
            ],
            makeView: { AnyView(CalendarWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .battery, title: "Battery", summary: "Charge, charging state and time remaining.",
            symbol: "battery.75percent", category: .information, sizes: [.small, .wide], defaultSize: .small,
            options: [
                WidgetOption(key: "showTime", title: "Time remaining", control: .toggle(default: true)),
            ],
            needs: [.power],
            makeView: { AnyView(BatteryWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .wifi, title: "Wi-Fi", summary: "Connection, signal and link rate. The network name needs Location access.",
            symbol: "wifi", category: .information, sizes: [.small, .wide], defaultSize: .small,
            needs: [.network],
            makeView: { AnyView(WiFiWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .music, title: "Music", summary: "What's playing in Music or Spotify (Music feature).",
            symbol: "music.note", category: .information, sizes: [.wide, .medium, .large], defaultSize: .wide,
            options: [
                WidgetOption(key: "artwork", title: "Show artwork", control: .toggle(default: true)),
            ],
            makeView: { AnyView(MusicWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .weather, title: "Weather", summary: "Current conditions.",
            symbol: "cloud.sun.fill", category: .information, sizes: [.small, .wide], defaultSize: .small,
            availability: .unavailable("Needs a weather source. Apple's WeatherKit requires a paid Apple Developer membership for FOXNOTCH, and other services would receive your location, so this waits for the owner's decision."),
            makeView: { _ in AnyView(EmptyView()) }
        ),

        // System
        WidgetDefinition(
            kind: .cpu, title: "CPU", summary: "Processor usage, as a ring, a graph or a number.",
            symbol: "cpu", category: .system, sizes: [.small, .wide], defaultSize: .small,
            options: [metricStyle],
            needs: [.cpu],
            makeView: { AnyView(MetricWidget(context: $0, metric: .cpu)) }
        ),
        WidgetDefinition(
            kind: .gpu, title: "GPU", summary: "Graphics processor usage, as the GPU driver reports it.",
            symbol: "square.stack.3d.up.fill", category: .system, sizes: [.small, .wide], defaultSize: .small,
            options: [metricStyle],
            needs: [.gpu],
            makeView: { AnyView(MetricWidget(context: $0, metric: .gpu)) }
        ),
        WidgetDefinition(
            kind: .memory, title: "Memory", summary: "Memory used and memory pressure.",
            symbol: "memorychip", category: .system, sizes: [.small, .wide], defaultSize: .small,
            options: [metricStyle],
            needs: [.memory],
            makeView: { AnyView(MetricWidget(context: $0, metric: .memory)) }
        ),
        WidgetDefinition(
            kind: .temperature, title: "Temperature", summary: "macOS thermal pressure and the battery's temperature (CPU/GPU temperatures aren't available).",
            symbol: "thermometer.medium", category: .system, sizes: [.small, .wide], defaultSize: .small,
            needs: [.thermal],
            makeView: { AnyView(TemperatureWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .fans, title: "Fan Speed", summary: "Fan RPM.",
            symbol: "fan", category: .system, sizes: [.small], defaultSize: .small,
            availability: .unavailable("macOS has no public interface for fan speed on Apple silicon (see System Stats › Cooling)."),
            makeView: { _ in AnyView(EmptyView()) }
        ),
        WidgetDefinition(
            kind: .network, title: "Network", summary: "Download and upload speed with a live graph.",
            symbol: "arrow.up.arrow.down", category: .system, sizes: [.small, .wide, .medium], defaultSize: .wide,
            needs: [.network],
            makeView: { AnyView(NetworkWidget(context: $0)) }
        ),
        WidgetDefinition(
            kind: .storage, title: "Storage", summary: "Free space on the startup disk.",
            symbol: "internaldrive", category: .system, sizes: [.small, .wide], defaultSize: .small,
            needs: [.storage],
            makeView: { AnyView(StorageWidget(context: $0)) }
        ),
    ]

    private static let metricStyle = WidgetOption(
        key: "style", title: "Style",
        control: .choice([("ring", "Ring"), ("graph", "Graph"), ("number", "Number")], default: "ring")
    )
}

/// The library shown in the editor: available widgets by category, plus
/// what can't be offered and why.
@MainActor
enum WidgetLibrary {
    static func widgets(in category: WidgetCategory) -> [WidgetDefinition] {
        WidgetRegistry.all.filter { $0.category == category }
    }

    /// Why native Apple widgets can't be placed in FOXNOTCH (checked in the
    /// macOS SDK: WidgetKit's `WidgetCenter` only lets an app reload and
    /// list its *own* widgets; there is no public API to list, render or
    /// host other apps' widgets outside the system's widget hosts).
    static let appleWidgetsExplanation = """
    macOS shows WidgetKit widgets only on the desktop and in Notification Center. Apple offers no public API for another app to list, render or interact with them, so Apple Calendar, Weather, Clock, Batteries, Reminders, Photos, Stocks or Screen Time widgets can't appear inside FOXNOTCH. FOXNOTCH won't imitate them or capture them from the screen.

    Real-data FOXNOTCH widgets cover several of them: Calendar (your calendars, via EventKit), Digital and Analog Clock (any time zone, for world clocks) and Battery.
    """
}

/// Reads and writes widget options, filling in each option's default.
enum WidgetConfigurationManager {
    static func value(_ key: String, of instance: WidgetInstance, in definition: WidgetDefinition) -> WidgetOptionValue {
        if let stored = instance.options[key] { return stored }
        return definition.options.first { $0.key == key }?.defaultValue ?? .bool(false)
    }

    static func set(_ value: WidgetOptionValue, for key: String, on instance: inout WidgetInstance) {
        instance.options[key] = value
    }

    /// A new widget with every option at its default.
    @MainActor
    static func makeInstance(_ kind: WidgetKind, size: WidgetSize? = nil) -> WidgetInstance? {
        guard let definition = WidgetRegistry.definition(kind), definition.availability.isAvailable else { return nil }
        let chosen = size.flatMap { definition.sizes.contains($0) ? $0 : nil } ?? definition.defaultSize
        return WidgetInstance(kind: kind, size: chosen)
    }

    /// Time zones offered for clocks: the user's own first, then a list of
    /// well-known cities.
    static let timeZones: [(id: String, title: String)] = {
        let ids = [
            "America/Los_Angeles", "America/Denver", "America/Chicago", "America/New_York", "America/Sao_Paulo",
            "Europe/London", "Europe/Paris", "Europe/Berlin", "Europe/Moscow", "Africa/Cairo", "Asia/Dubai",
            "Asia/Kolkata", "Asia/Singapore", "Asia/Shanghai", "Asia/Tokyo", "Australia/Sydney", "Pacific/Auckland",
        ]
        let list = ids.compactMap { id -> (String, String)? in
            guard TimeZone(identifier: id) != nil else { return nil }
            let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
            return (id, city)
        }
        return [("", "This Mac's time zone")] + list
    }()
}
