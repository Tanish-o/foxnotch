import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Sizes of the home screen inside the expanded island.
@MainActor
enum IdleHomeLayout {
    static let barHeight: CGFloat = 20

    static func contentWidth(for layout: HomeLayout) -> CGFloat {
        layout.canvasWidth
    }

    static func contentHeight(for layout: HomeLayout) -> CGFloat {
        layout.resolvedCanvasHeight + 6 + barHeight
    }
}

/// The home screen in the expanded island: the saved layout's widgets, the
/// layout switcher and a Customise button.
struct IdleHomeView: View {
    let feature: HomeFeature

    var body: some View {
        let layout = feature.layouts.live
        VStack(spacing: 6) {
            HomeCanvasView(layout: layout, data: feature.data)
            HomeBar(feature: feature, layout: layout)
                .frame(height: IdleHomeLayout.barHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { demand(layout) }
        .onChange(of: layout.dataNeeds) { demand(layout) }
        .onDisappear { feature.data.release("island") }
    }

    private func demand(_ layout: HomeLayout) {
        feature.data.demand("island", needs: layout.dataNeeds, interval: 2)
    }
}

private struct HomeBar: View {
    let feature: HomeFeature
    let layout: HomeLayout

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(feature.layouts.saved.layouts) { item in
                    Button {
                        feature.layouts.activate(item.id)
                    } label: {
                        if item.id == layout.id {
                            Label(item.name, systemImage: "checkmark")
                        } else {
                            Text(item.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 8.5, weight: .bold))
                    Text(layout.name).font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                }
                .foregroundStyle(Theme.secondaryText)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Switch home screen")

            Spacer(minLength: 0)

            Button {
                feature.openEditor()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 9, weight: .bold))
                    Text("Customise").font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 8)
                .frame(height: 18)
                .background(Capsule().fill(Theme.raised))
            }
            .buttonStyle(.plain)
            .help("Edit the home screen: widgets, layout, look and presets")
        }
    }
}

// MARK: - Canvas

/// A home screen's widgets at their saved positions, on its background.
/// Read-only: the island and the editor's collapsed preview use it; the
/// editor uses `EditableHomeCanvas`.
struct HomeCanvasView: View {
    let layout: HomeLayout
    let data: HomeDataHub

    var body: some View {
        let canvas = HomeCanvas.size(for: layout)
        ZStack(alignment: .topLeading) {
            HomeBackground(theme: layout.theme)
                .frame(width: canvas.width, height: canvas.height)
                .clipShape(RoundedRectangle(cornerRadius: layout.theme.cornerRadius + 4, style: .continuous))
            ForEach(layout.widgets) { widget in
                if let definition = WidgetRegistry.definition(widget.kind) {
                    let rect = HomeCanvas.fit(widget.frame?.rect(in: canvas) ?? .zero,
                                              minimum: WidgetRegistry.minSize(for: widget.kind), in: canvas)
                    WidgetCell(instance: widget, definition: definition, layout: layout, data: data, size: rect.size)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                }
            }
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
        // A colour, gradient or picture background is the user's own dark
        // backdrop (dimmed for legibility): widgets on it keep light text in
        // every appearance. With no background they follow the island.
        .modifier(DarkOnCustomBackground(active: layout.theme.background != .none))
    }
}

struct DarkOnCustomBackground: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.environment(\.colorScheme, .dark) } else { content }
    }
}

/// One widget with its background, padding and clipping.
struct WidgetCell: View {
    let instance: WidgetInstance
    let definition: WidgetDefinition
    let layout: HomeLayout
    let data: HomeDataHub
    let size: CGSize

    var body: some View {
        let theme = layout.theme
        let padding = layout.density.padding
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
        let content = CGSize(width: max(0, size.width - 2 * padding), height: max(0, size.height - 2 * padding))
        definition.makeView(WidgetContext(instance: instance, definition: definition, theme: theme, data: data, frame: content))
            .foregroundStyle(Theme.primaryText)
            .frame(width: content.width, height: content.height)
            .padding(padding)
            .background { WidgetChrome(theme: theme, shape: shape) }
            // Content never spills outside its widget.
            .clipShape(shape)
            .overlay { if theme.widgetStyle == .glass { LiquidGlassEdge(theme: theme, shape: shape) } }
            .modifier(GlassColorScheme(theme: theme))
    }
}

/// Liquid Glass widgets can be forced light or dark (text, icons and the
/// glass itself follow); System leaves them to their surroundings.
struct GlassColorScheme: ViewModifier {
    let theme: HomeTheme
    func body(content: Content) -> some View {
        if theme.widgetStyle == .glass, let scheme = theme.glassAppearance.colorScheme {
            content.environment(\.colorScheme, scheme)
        } else {
            content
        }
    }
}

/// The glass's body: a blur of what's behind, a tint and a soft
/// reflection, tuned for each appearance so text stays readable.
private struct LiquidGlassFill<S: InsettableShape>: View {
    let theme: HomeTheme
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            shape.fill(dark ? Material.ultraThinMaterial : Material.regularMaterial)
            // Tint: smoky in dark, milky in light; the opacity slider adds to it.
            shape.fill(dark ? Color.white.opacity(theme.widgetOpacity)
                            : Color.white.opacity(min(0.85, 0.45 + theme.widgetOpacity)))
            // A whisper of the accent so the glass belongs to the theme.
            shape.fill(theme.accent.color.opacity(dark ? 0.06 : 0.05))
            // Reflection: light falling on the top of the glass.
            shape.fill(LinearGradient(
                colors: [Color.white.opacity(dark ? 0.14 : 0.55), Color.white.opacity(0)],
                startPoint: .top, endPoint: .center
            ))
        }
    }
}

/// The glass's rim: bright at the top where light catches it, fading to a
/// touch of the accent at the bottom.
private struct LiquidGlassEdge<S: InsettableShape>: View {
    let theme: HomeTheme
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        shape.strokeBorder(
            LinearGradient(
                colors: dark
                    ? [Color.white.opacity(0.28), Color.white.opacity(0.06), theme.accent.color.opacity(0.35)]
                    : [Color.white.opacity(0.95), Color.black.opacity(0.06), theme.accent.color.opacity(0.35)],
                startPoint: .top, endPoint: .bottom
            ),
            lineWidth: 0.8
        )
        .allowsHitTesting(false)
    }
}

struct WidgetChrome<S: InsettableShape>: View {
    let theme: HomeTheme
    let shape: S

    var body: some View {
        switch theme.widgetStyle {
        case .glass:
            LiquidGlassFill(theme: theme, shape: shape)
        case .solid:
            shape.fill(theme.accent.color.opacity(theme.widgetOpacity))
        case .outline:
            shape.strokeBorder(theme.accent.color.opacity(0.25 + theme.widgetOpacity), lineWidth: 1)
        case .plain:
            Color.clear
        }
    }
}

// MARK: - Background

/// The home screen's own background (colour, gradient or image) with the
/// optional ambient light. The ambient light redraws at 6 fps only while
/// visible and only when switched on.
struct HomeBackground: View {
    let theme: HomeTheme

    var body: some View {
        ZStack {
            switch theme.background {
            case .none:
                Color.clear
            case .color:
                theme.backgroundColor.color
            case .gradient:
                LinearGradient(colors: [theme.gradientStart.color, theme.gradientEnd.color],
                               startPoint: unitPoint(theme.gradientAngle + 180), endPoint: unitPoint(theme.gradientAngle))
            case .image:
                if let image = LayoutPersistenceManager.wallpaper(named: theme.wallpaper) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    theme.backgroundColor.color
                }
            }
            if theme.background != .none, theme.backgroundDim > 0 {
                Color.black.opacity(theme.backgroundDim)
            }
            if theme.ambientIntensity > 0 {
                AmbientLight(color: theme.accent.color, intensity: theme.ambientIntensity)
            }
        }
        .allowsHitTesting(false)
    }

    /// A point on the unit square's edge for an angle (0° = right, 90° = down).
    private func unitPoint(_ degrees: Double) -> UnitPoint {
        let radians = degrees * .pi / 180
        return UnitPoint(x: 0.5 + cos(radians) / 2, y: 0.5 + sin(radians) / 2)
    }
}

private struct AmbientLight: View {
    let color: Color
    let intensity: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A slow drift: 6 redraws a second, 3 in Low Power Mode, none while
        // nobody can see it; a still glow with Reduce Motion.
        let energy = EnergyMonitor.shared
        TimelineView(AmbientSchedule(interval: energy.isSaving ? 1.0 / 3 : 1.0 / 6,
                                     paused: !energy.animationsRunning || reduceMotion)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                for (index, speed) in [0.07, 0.05].enumerated() {
                    let phase = t * speed + Double(index) * 2.1
                    let center = CGPoint(x: size.width * (0.5 + 0.38 * cos(phase)),
                                         y: size.height * (0.5 + 0.3 * sin(phase * 1.3)))
                    let radius = max(size.width, size.height) * 0.45
                    context.fill(
                        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                        with: .radialGradient(Gradient(colors: [color.opacity(0.22 * intensity), .clear]),
                                              center: center, startRadius: 0, endRadius: radius)
                    )
                }
            }
        }
    }
}

/// `.periodic`, or a single entry (a still frame) while paused.
private struct AmbientSchedule: TimelineSchedule {
    let interval: TimeInterval
    let paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = startDate
        let step = mode == .lowFrequency ? 1 : interval
        let paused = paused
        return AnyIterator {
            guard let date = next else { return nil }
            next = paused ? nil : date.addingTimeInterval(step)
            return date
        }
    }
}

// MARK: - Collapsed island

/// One item beside the notch while the island is collapsed.
struct CompactItemView: View {
    enum Side { case leading, trailing }

    let item: CompactItem
    let data: HomeDataHub
    let accent: Color
    let side: Side
    /// Distinguishes the island's wings from the editor's preview of them.
    var demandPrefix = "wing"

    static func width(for item: CompactItem) -> CGFloat {
        switch item {
        case .none: 0
        case .time: 58
        case .date: 52
        case .battery: 54
        case .cpu, .memory: 50
        case .network: 66
        case .temperature: 52
        }
    }

    var body: some View {
        content
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Theme.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: side == .leading ? .leading : .trailing)
            .onAppear {
                if !item.needs.isEmpty { data.demand(key, needs: item.needs, interval: 5) }
            }
            .onDisappear { data.release(key) }
    }

    private var key: String { "\(demandPrefix)-\(side)" }

    @ViewBuilder private var content: some View {
        switch item {
        case .none:
            Color.clear
        case .time:
            TimelineView(.everyMinute) { timeline in
                Text(timeline.date.formatted(date: .omitted, time: .shortened))
            }
        case .date:
            TimelineView(.everyMinute) { timeline in
                Text(timeline.date.formatted(.dateTime.weekday(.abbreviated).day()))
            }
        case .battery:
            HStack(spacing: 4) {
                if let power = data.power, power.hasBattery {
                    BatteryGlyph(percent: power.percent, charging: power.isCharging, onAdapter: power.onAdapter, width: 20)
                    Text(power.percent.map { "\($0)%" } ?? StatsFormat.unavailable)
                } else {
                    Image(systemName: "battery.0percent").foregroundStyle(Theme.tertiaryText)
                }
            }
        case .cpu:
            label("cpu", StatsFormat.percent(data.cpu?.total))
        case .memory:
            label("memorychip", StatsFormat.percent(data.memory?.usedFraction))
        case .network:
            label("arrow.down", StatsFormat.rate(data.network?.downloadRate))
        case .temperature:
            if let thermal = data.thermal {
                let status = TemperatureStatus(thermal.pressure)
                HStack(spacing: 3) {
                    Image(systemName: status.symbol).foregroundStyle(status.color)
                    Text(thermal.batteryTemperature.map { StatsFormat.temperature($0) } ?? status.label)
                }
            } else {
                Text(StatsFormat.unavailable)
            }
        }
    }

    private func label(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(accent)
            Text(text)
        }
    }
}
