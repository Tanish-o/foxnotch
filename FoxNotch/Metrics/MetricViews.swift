import SwiftUI

/// Colours of the dashboard, in FOXNOTCH's purple-on-black language.
enum StatsPalette {
    static let cpu = Theme.purple
    static let gpu = Color(red: 1.0, green: 0.45, blue: 0.78)
    static let memory = Color(red: 0.38, green: 0.76, blue: 1.0)
    static let download = Color(red: 0.32, green: 0.86, blue: 0.64)
    static let upload = Theme.purpleLight
    static let power = Color(red: 1.0, green: 0.8, blue: 0.32)
    static let storage = Color(red: 0.55, green: 0.62, blue: 1.0)

    static let cool = Color(red: 0.38, green: 0.78, blue: 1.0)
    static let normal = Color(red: 0.36, green: 0.86, blue: 0.5)
    static let warm = Color(red: 1.0, green: 0.66, blue: 0.25)
    static let hot = Color(red: 1.0, green: 0.36, blue: 0.36)

    static let panel = Theme.card
    static let track = Theme.hairline

    /// Green → amber → red as a load rises.
    static func load(_ fraction: Double) -> Color {
        switch fraction {
        case ..<0.6: normal
        case ..<0.85: warm
        default: hot
        }
    }
}

/// Cool / Normal / Warm / Hot for a temperature or a thermal state.
enum TemperatureStatus {
    case cool, normal, warm, hot

    /// FOXNOTCH's bands for a battery pack: lithium-ion cells are happiest
    /// around 20–40 °C; Apple advises against use in heat above ~35 °C
    /// ambient, which puts a working pack well above that.
    init(batteryCelsius celsius: Double) {
        switch celsius {
        case ..<28: self = .cool
        case ..<40: self = .normal
        case ..<46: self = .warm
        default: self = .hot
        }
    }

    init(_ pressure: ThermalPressure) {
        switch pressure {
        case .nominal: self = .normal
        case .fair: self = .warm
        case .serious, .critical: self = .hot
        }
    }

    var label: String {
        switch self {
        case .cool: "Cool"
        case .normal: "Normal"
        case .warm: "Warm"
        case .hot: "Hot"
        }
    }

    var color: Color {
        switch self {
        case .cool: StatsPalette.cool
        case .normal: StatsPalette.normal
        case .warm: StatsPalette.warm
        case .hot: StatsPalette.hot
        }
    }

    var symbol: String {
        switch self {
        case .cool: "thermometer.low"
        case .normal: "thermometer.medium"
        case .warm, .hot: "thermometer.high"
        }
    }
}

enum StatsFormat {
    static let unavailable = "—"

    static func percent(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return unavailable }
        return "\(Int((fraction * 100).rounded()))%"
    }

    static func memory(_ bytes: UInt64?) -> String {
        guard let bytes else { return unavailable }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    static func file(_ bytes: Int64?) -> String {
        guard let bytes else { return unavailable }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func rate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond, bytesPerSecond.isFinite else { return unavailable }
        if bytesPerSecond < 1000 { return "\(Int(bytesPerSecond)) B/s" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    static func watts(_ value: Double?, signed: Bool = false) -> String {
        guard let value, value.isFinite else { return unavailable }
        let text = String(format: "%.1f W", abs(value))
        guard signed, abs(value) >= 0.05 else { return text }
        return (value > 0 ? "+" : "−") + text
    }

    private static let temperatureFormatter: MeasurementFormatter = {
        let formatter = MeasurementFormatter()
        formatter.numberFormatter.maximumFractionDigits = 1
        formatter.numberFormatter.minimumFractionDigits = 1
        return formatter
    }()

    /// In the user's preferred unit (°C or °F).
    static func temperature(_ celsius: Double?) -> String {
        guard let celsius else { return unavailable }
        return temperatureFormatter.string(from: Measurement(value: celsius, unit: UnitTemperature.celsius))
    }

    static func duration(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// A number that rolls to its new value.
struct StatNumber: View {
    let text: String
    var value: Double
    var size: CGFloat = 13
    var weight: Font.Weight = .semibold
    var color: Color = Theme.primaryText

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: weight, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            // No rolling-digit transition: it cost ~0.15 s of CPU per reading.
    }
}

/// Circular gauge 0...1. Nil shows an empty track.
///
/// Only the arc's length animates (an `Animatable` shape), against a fixed
/// gradient and without a live shadow: animating the gradient and shadow
/// as well cost about a second of CPU per reading.
struct StatRing<Center: View>: View {
    var value: Double?
    var tint: Color
    var lineWidth: CGFloat = 4.5
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(StatsPalette.track, lineWidth: lineWidth)
            RingArc(progress: min(1, max(0, value ?? 0)))
                .stroke(
                    AngularGradient(colors: [tint.opacity(0.55), tint], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(StatsMotion.value, value: StatsMotion.step(value))
            center
        }
    }
}

/// Arc from 12 o'clock (before rotation: 3 o'clock) clockwise over
/// `progress` of a full turn.
private struct RingArc: Shape {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard progress > 0.001 else { return path }
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(0),
            endAngle: .degrees(360 * progress),
            clockwise: false
        )
        return path
    }
}

/// Horizontal bar 0...1.
struct StatBar: View {
    var value: Double?
    var tint: Color
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(StatsPalette.track)
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: proxy.size.width * min(1, max(0, value ?? 0)))
            }
        }
        .frame(height: height)
        .animation(StatsMotion.value, value: StatsMotion.step(value))
    }
}

/// Live graph of a history, newest reading on the right. Drawn in one
/// Canvas, so a refresh is a single cheap redraw.
struct Sparkline: View {
    var values: [Double]
    var tint: Color
    /// Fixed top of the scale (e.g. 1 for percentages); nil scales to the
    /// highest reading shown, with `minimumScale` as a floor.
    var maxValue: Double?
    var minimumScale: Double = 1
    var lineWidth: CGFloat = 1.5
    var filled = true

    var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            let top = maxValue ?? max(minimumScale, (values.max() ?? 0) * 1.15)
            guard top > 0 else { return }
            let step = size.width / CGFloat(StatHistory.capacity - 1)
            let startX = size.width - CGFloat(values.count - 1) * step
            let points = values.enumerated().map { index, value in
                CGPoint(
                    x: startX + CGFloat(index) * step,
                    y: size.height - CGFloat(min(1, max(0, value / top))) * (size.height - lineWidth) - lineWidth / 2
                )
            }
            var line = Path()
            line.move(to: points[0])
            for index in 1..<points.count {
                // Midpoint smoothing: soft curves without overshoot.
                let previous = points[index - 1], point = points[index]
                let mid = CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2)
                line.addQuadCurve(to: mid, control: previous)
                if index == points.count - 1 { line.addLine(to: point) }
            }
            if filled {
                var area = line
                area.addLine(to: CGPoint(x: points.last!.x, y: size.height))
                area.addLine(to: CGPoint(x: points[0].x, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.35), tint.opacity(0.02)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                ))
            }
            context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            // The newest reading glows.
            if let last = points.last {
                let dot = CGRect(x: last.x - 2, y: last.y - 2, width: 4, height: 4)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(tint.opacity(0.25)))
                context.fill(Path(ellipseIn: dot), with: .color(tint))
            }
        }
        .overlay {
            if values.count < 2 {
                Text("Collecting…")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
    }
}

/// Small coloured label, e.g. "Normal".
struct StatusBadge: View {
    let text: String
    let color: Color
    var symbol: String?

    var body: some View {
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 8.5, weight: .bold))
            }
            Text(text).font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .frame(height: 16)
        .background(Capsule().fill(color.opacity(0.16)))
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 0.5))
        .animation(.smooth(duration: 0.3), value: text)
    }
}

/// A battery outline filled to its charge, with a bolt while charging.
struct BatteryGlyph: View {
    var percent: Int?
    var charging: Bool
    var onAdapter: Bool
    var width: CGFloat = 30

    var body: some View {
        let height = width * 0.48
        let fraction = Double(percent ?? 0) / 100
        let fill: Color = charging || onAdapter
            ? StatsPalette.normal
            : (fraction < 0.1 ? StatsPalette.hot : (fraction < 0.2 ? StatsPalette.warm : Theme.primaryText))
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height * 0.28, style: .continuous)
                    .stroke(Theme.secondaryText, lineWidth: 1.2)
                RoundedRectangle(cornerRadius: height * 0.18, style: .continuous)
                    .fill(fill)
                    .frame(width: max(0, (width - 4) * fraction))
                    .padding(2)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: height * 0.62, weight: .black))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: width, height: height)
            RoundedRectangle(cornerRadius: 1)
                .fill(Theme.secondaryText)
                .frame(width: 2, height: height * 0.36)
        }
        .animation(StatsMotion.value, value: percent)
    }
}

/// The rounded tile every metric sits in.
struct StatPanel<Content: View>: View {
    var title: String?
    var symbol: String?
    var tint: Color = Theme.purpleLight
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                HStack(spacing: 5) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    Text(title.uppercased())
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let trailing {
                        Text(trailing)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(StatsPalette.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.wash(0.06), lineWidth: 0.5)
                )
        )
    }
}

/// "Label ........ value" row used in the detail panes.
struct StatRow: View {
    let label: String
    let value: String
    var valueColor: Color = Theme.primaryText

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(value)
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .lineLimit(1)
        }
        .font(.system(size: 10.5, weight: .medium))
    }
}

/// A short explanation of something macOS doesn't expose.
struct UnavailableNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "lock.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .padding(.top, 2)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 9.5, weight: .medium))
        .foregroundStyle(Theme.tertiaryText)
    }
}

/// How readings move. Every animation frame redraws the whole dashboard
/// (~4 ms of CPU), so gauges animate briefly and only when a value moved
/// noticeably (5 percentage points or more); small changes between
/// readings snap. Numbers change in place. Measured with
/// `FoxNotch --benchmark-stats` (Debug builds).
enum StatsMotion {
    static let value = Animation.easeOut(duration: 0.25)

    /// The 5-point bucket a 0...1 value falls in: gauges animate only when
    /// it changes.
    static func step(_ value: Double?) -> Int {
        Int(((value ?? 0) * 100 / 5).rounded())
    }
}

/// A fixed-length series of readings for the live graphs.
struct StatHistory: Equatable {
    static let capacity = 60
    private(set) var values: [Double] = []

    mutating func append(_ value: Double?) {
        guard let value, value.isFinite else { return }
        values.append(value)
        if values.count > Self.capacity { values.removeFirst(values.count - Self.capacity) }
    }

    mutating func removeAll() { values.removeAll() }
}

enum PowerText {
    static func status(_ power: PowerStats?) -> String {
        guard let power else { return "Reading…" }
        guard power.hasBattery else { return power.onAdapter ? "On power adapter" : "No battery" }
        if power.isCharging { return "Charging" }
        if power.onAdapter { return power.isCharged ? "Charged" : "On adapter · not charging" }
        return "On battery"
    }
}
