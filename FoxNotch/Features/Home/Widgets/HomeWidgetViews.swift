import AppKit
import SwiftUI

// Home screen widgets. Each draws real data from `WidgetContext.data` (or
// the clock) and says plainly when something is unavailable. Clocks use
// TimelineView schedules that tick only as often as they display (every
// minute, or every second with seconds shown); nothing here animates
// continuously except the FOX widget, at a few frames per second.

/// Small caption line at the top of a widget.
private struct WidgetCaption: View {
    let context: WidgetContext
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 8.5 * context.theme.fontScale, weight: .bold))
                .foregroundStyle(context.accent)
            Text(text.uppercased())
                .font(context.font(8.5, .semibold))
                .tracking(0.4)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
        }
    }
}

/// "Unavailable" content with a one-line reason.
private struct WidgetUnavailable: View {
    let context: WidgetContext
    let symbol: String
    let message: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
            Text(message)
                .font(context.font(9.5, .medium))
                .foregroundStyle(Theme.tertiaryText)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    /// Ticks on the second or on the minute boundary.
    static func clock(seconds: Bool) -> PeriodicTimelineSchedule {
        let start = Calendar.current.dateInterval(of: seconds ? .second : .minute, for: .now)?.start ?? .now
        return .periodic(from: start, by: seconds ? 1 : 60)
    }
}

private func timeZone(_ context: WidgetContext) -> TimeZone {
    let id = context.string("timeZone")
    return id.isEmpty ? .current : (TimeZone(identifier: id) ?? .current)
}

// MARK: - Personal

struct DigitalClockWidget: View {
    let context: WidgetContext

    var body: some View {
        let seconds = context.bool("seconds")
        TimelineView(.clock(seconds: seconds)) { timeline in
            let zone = timeZone(context)
            let label = context.string("label")
            let big: CGFloat = context.isCompact ? 20 : (context.frame.height > 100 ? 40 : 28)
            VStack(alignment: context.isCompact ? .center : .leading, spacing: 1) {
                if !context.isCompact || !label.isEmpty {
                    Text(label.isEmpty ? (zone == .current ? "Now" : cityName(zone)) : label)
                        .font(context.font(9.5, .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                Text(timeText(timeline.date, zone: zone, seconds: seconds))
                    .font(context.font(big, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !context.isCompact {
                    Text(dateText(timeline.date, zone: zone))
                        .font(context.font(10, .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: context.isCompact ? .center : .leading)
        }
    }

    private func timeText(_ date: Date, zone: TimeZone, seconds: Bool) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        let hour24 = context.bool("hour24")
        formatter.dateFormat = (hour24 ? "HH:mm" : "h:mm") + (seconds ? ":ss" : "") + (hour24 ? "" : " a")
        return formatter.string(from: date)
    }

    private func dateText(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        var text = formatter.string(from: date)
        if zone != .current {
            let offset = zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)
            let hours = Double(offset) / 3600
            text += String(format: hours == hours.rounded() ? " · %+.0f h" : " · %+.1f h", hours)
        }
        return text
    }
}

private func cityName(_ zone: TimeZone) -> String {
    zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
}

struct AnalogClockWidget: View {
    let context: WidgetContext

    var body: some View {
        let seconds = context.bool("seconds")
        TimelineView(.clock(seconds: seconds)) { timeline in
            let zone = timeZone(context)
            let label = context.string("label")
            VStack(spacing: 3) {
                ClockFace(date: timeline.date, zone: zone, seconds: seconds, accent: context.accent)
                    .aspectRatio(1, contentMode: .fit)
                if !label.isEmpty || zone != .current, context.frame.height > 70 {
                    Text(label.isEmpty ? cityName(zone) : label)
                        .font(context.font(9, .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ClockFace: View {
    let date: Date
    let zone: TimeZone
    let seconds: Bool
    let accent: Color

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(Theme.primaryText.opacity(0.06)))
            for tick in 0..<12 {
                let angle = Double(tick) / 12 * 2 * .pi
                let outer = radius * 0.9, inner = radius * (tick % 3 == 0 ? 0.74 : 0.8)
                var path = Path()
                path.move(to: CGPoint(x: center.x + sin(angle) * inner, y: center.y - cos(angle) * inner))
                path.addLine(to: CGPoint(x: center.x + sin(angle) * outer, y: center.y - cos(angle) * outer))
                context.stroke(path, with: .color(Theme.primaryText.opacity(tick % 3 == 0 ? 0.7 : 0.35)), lineWidth: tick % 3 == 0 ? 1.6 : 1)
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
            let minute = Double(parts.minute ?? 0) + (seconds ? Double(parts.second ?? 0) / 60 : 0)
            let hour = Double((parts.hour ?? 0) % 12) + minute / 60
            func hand(_ fraction: Double, length: CGFloat, width: CGFloat, color: Color) {
                let angle = CGFloat(fraction) * 2 * .pi
                var path = Path()
                path.move(to: center)
                path.addLine(to: CGPoint(x: center.x + sin(angle) * length, y: center.y - cos(angle) * length))
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            hand(hour / 12, length: radius * 0.5, width: 2.6, color: Theme.primaryText)
            hand(minute / 60, length: radius * 0.75, width: 1.8, color: Theme.primaryText)
            if seconds {
                hand(Double(parts.second ?? 0) / 60, length: radius * 0.82, width: 1, color: accent)
            }
            context.fill(Path(ellipseIn: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5)), with: .color(accent))
        }
    }
}

struct DateWidget: View {
    let context: WidgetContext

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let date = timeline.date
            switch context.string("style") {
            case "full":
                VStack(alignment: .leading, spacing: 2) {
                    Text(date.formatted(.dateTime.weekday(.wide)))
                        .font(context.font(10, .semibold))
                        .foregroundStyle(context.accent)
                    Text(date.formatted(.dateTime.day().month(.wide).year()))
                        .font(context.font(context.isCompact ? 12 : 16, .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            case "numeric":
                Text(date.formatted(date: .numeric, time: .omitted))
                    .font(context.font(context.isCompact ? 14 : 20, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.primaryText)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            default:
                VStack(spacing: 0) {
                    Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(context.font(9.5, .bold))
                        .foregroundStyle(context.accent)
                    Text(date.formatted(.dateTime.day()))
                        .font(context.font(context.frame.height > 80 ? 34 : 24, .semibold))
                        .foregroundStyle(Theme.primaryText)
                    if !context.isCompact || context.frame.height > 60 {
                        Text(date.formatted(.dateTime.month(.wide)))
                            .font(context.font(9, .medium))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct GreetingWidget: View {
    let context: WidgetContext

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let name = context.string("name").trimmingCharacters(in: .whitespaces)
            VStack(alignment: .leading, spacing: 3) {
                Text(greeting(for: timeline.date) + (name.isEmpty ? "" : ", \(name)"))
                    .font(context.font(context.frame.height > 100 ? 22 : 16, .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if context.bool("showDate") {
                    Text(timeline.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(context.font(10.5, .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func greeting(for date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Good night"
        }
    }
}

/// The fox, sitting in its own little scene. To stay nearly free it
/// redraws only when something changes: a blink every 4 s, with the tail
/// moving to a new rest position and the ear flicking every third blink.
/// Dozing, the "z" steps once a second.
struct FoxWidget: View {
    let context: WidgetContext

    static let blinkPeriod: TimeInterval = 4
    static let blinkLength: TimeInterval = 0.16

    var body: some View {
        let sleepy = context.bool("sleepy")
        Group {
            if !EnergyMonitor.shared.animationsRunning {
                // Nobody can see it: one still frame, no timer.
                canvas(at: Date(), sleepy: sleepy)
            } else if sleepy {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in canvas(at: timeline.date, sleepy: true) }
            } else {
                TimelineView(FoxBlinkSchedule()) { timeline in canvas(at: timeline.date, sleepy: false) }
            }
        }
        // Its own offscreen layer: a redraw touches only the fox.
        .drawingGroup()
        .accessibilityLabel(sleepy ? "FOX, dozing" : "FOX")
    }

    private func canvas(at date: Date, sleepy: Bool) -> some View {
        Canvas { gc, size in
            let t = date.timeIntervalSinceReferenceDate
            var pose = FoxPose()
            pose.x = 0
            pose.facing = -1
            pose.sit = 1
            if sleepy {
                pose.sleep = 1
                pose.zzz = (t / 3).truncatingRemainder(dividingBy: 1) + 0.2
            } else {
                let cycle = Int(t / Self.blinkPeriod)
                let blinking = t.truncatingRemainder(dividingBy: Self.blinkPeriod) < Self.blinkLength
                pose.eyeOpen = blinking ? 0.1 : 1
                pose.earFlick = blinking && cycle % 3 == 0 ? 1 : 0
                pose.tailWag = [-0.25, 0.1, 0.3, -0.05][cycle % 4]
                pose.tailLift = 0.15
            }
            let scale = min(1.6, max(0.8, min(size.width / 60, size.height / 44)))
            FoxRenderer.draw(pose, in: &gc, origin: CGPoint(x: size.width / 2, y: size.height * 0.82), scale: scale)
        }
    }
}

/// The moments the FOX widget changes: each blink's start and end.
private struct FoxBlinkSchedule: TimelineSchedule {
    func entries(from startDate: Date, mode: TimelineScheduleMode) -> some Sequence<Date> {
        let period = FoxWidget.blinkPeriod
        let first = (startDate.timeIntervalSinceReferenceDate / period).rounded(.down) * period
        return sequence(state: (first, false)) { state -> Date? in
            let (cycleStart, endOfBlink) = state
            if endOfBlink {
                state = (cycleStart + period, false)
                return Date(timeIntervalSinceReferenceDate: cycleStart + FoxWidget.blinkLength)
            }
            state = (cycleStart, true)
            return Date(timeIntervalSinceReferenceDate: max(cycleStart, startDate.timeIntervalSinceReferenceDate))
        }
    }
}

// MARK: - Information

struct CalendarWidget: View {
    let context: WidgetContext

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            VStack(alignment: .leading, spacing: 4) {
                WidgetCaption(context: context, symbol: "calendar", text: "Up next")
                switch context.data.sources.calendar() {
                case .off:
                    WidgetUnavailable(context: context, symbol: "calendar.badge.exclamationmark", message: "Turn on the Calendar feature in Settings")
                case .needsAccess:
                    WidgetUnavailable(context: context, symbol: "lock.fill", message: "Calendar access needed (open the Calendar feature)")
                case .events(let events):
                    // As many as asked for, and as fit (each row is ~30 pt).
                    let fit = max(1, Int((context.frame.height - 16) / 30))
                    let upcoming = events.filter { $0.end > timeline.date }.prefix(min(fit, max(1, context.int("count"))))
                    if upcoming.isEmpty {
                        WidgetUnavailable(context: context, symbol: "checkmark.circle", message: "Nothing coming up")
                    } else {
                        ForEach(Array(upcoming)) { event in
                            EventRow(context: context, event: event, now: timeline.date)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { context.data.sources.openCalendar() }
        }
    }
}

private struct EventRow: View {
    let context: WidgetContext
    let event: HomeCalendarEvent
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(event.title)
                    .font(context.font(11, .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text(when)
                    .font(context.font(9.5, .medium))
                    .foregroundStyle(event.start <= now ? context.accent : Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    private var when: String {
        if event.isAllDay { return Calendar.current.isDateInToday(event.start) ? "All day" : event.start.formatted(.dateTime.weekday().day()) }
        if event.start <= now { return "Now · until \(event.end.formatted(date: .omitted, time: .shortened))" }
        let minutes = Int(event.start.timeIntervalSince(now) / 60)
        if minutes < 60 { return "In \(max(1, minutes)) min" }
        if Calendar.current.isDateInToday(event.start) { return event.start.formatted(date: .omitted, time: .shortened) }
        return event.start.formatted(.dateTime.weekday().hour().minute())
    }
}

struct BatteryWidget: View {
    let context: WidgetContext

    var body: some View {
        let power = context.data.power
        if let power, power.hasBattery {
            let layout = context.isCompact ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                BatteryGlyph(percent: power.percent, charging: power.isCharging, onAdapter: power.onAdapter, width: context.isCompact ? 30 : 38)
                VStack(alignment: context.isCompact ? .center : .leading, spacing: 1) {
                    Text(power.percent.map { "\($0)%" } ?? StatsFormat.unavailable)
                        .font(context.font(context.isCompact ? 15 : 20, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.primaryText)
                    Text(context.isCompact ? shortDetail(power) : detail(power))
                        .font(context.font(9, .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if power == nil {
            WidgetUnavailable(context: context, symbol: "battery.0percent", message: context.data.pendingText(.power))
        } else {
            WidgetUnavailable(context: context, symbol: "powerplug", message: "No battery")
        }
    }

    private func shortDetail(_ power: PowerStats) -> String {
        if context.bool("showTime") {
            if power.isCharging, let time = StatsFormat.duration(power.timeToFull) { return "Full in \(time)" }
            if !power.onAdapter, let time = StatsFormat.duration(power.timeToEmpty) { return "\(time) left" }
        }
        if power.isCharging { return "Charging" }
        return power.onAdapter ? "On adapter" : "On battery"
    }

    private func detail(_ power: PowerStats) -> String {
        if context.bool("showTime") {
            if power.isCharging, let time = StatsFormat.duration(power.timeToFull) { return "Full in \(time)" }
            if !power.onAdapter, let time = StatsFormat.duration(power.timeToEmpty) { return "\(time) left" }
        }
        return PowerText.status(power)
    }
}

struct WiFiWidget: View {
    let context: WidgetContext

    var body: some View {
        let wifi = context.data.network?.wifi
        Group {
            if context.data.network == nil {
                WidgetUnavailable(context: context, symbol: "wifi", message: context.data.pendingText(.network))
            } else if let wifi, wifi.poweredOn, let rssi = wifi.rssi {
                VStack(alignment: context.isCompact ? .center : .leading, spacing: 3) {
                    Image(systemName: rssi >= -67 ? "wifi" : (rssi >= -75 ? "wifi" : "wifi.exclamationmark"))
                        .font(.system(size: context.isCompact ? 17 : 15, weight: .semibold))
                        .foregroundStyle(context.accent)
                    Text(wifi.ssid ?? "Connected")
                        .font(context.font(11, .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Text("\(rssi) dBm" + (wifi.transmitRate.map { " · \(Int($0)) Mb/s" } ?? ""))
                        .font(context.font(9, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: context.isCompact ? .center : .leading)
                .help(wifi.ssid == nil ? "macOS shows the network name only to apps with Location access" : "")
            } else {
                WidgetUnavailable(context: context, symbol: "wifi.slash", message: wifi?.poweredOn == false ? "Wi-Fi off" : "Not connected")
            }
        }
    }
}

struct MusicWidget: View {
    let context: WidgetContext

    var body: some View {
        let sources = context.data.sources
        if !sources.musicEnabled() {
            WidgetUnavailable(context: context, symbol: "music.note", message: "Turn on the Music feature in Settings")
        } else if let music = sources.music() {
            let tall = context.frame.height > 100
            let layout = tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if context.bool("artwork") {
                    Group {
                        if let artwork = music.artwork {
                            Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8).fill(context.accent.opacity(0.25))
                                Image(systemName: "music.note").foregroundStyle(context.accent)
                            }
                        }
                    }
                    .frame(width: tall ? 64 : 40, height: tall ? 64 : 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: music.isPlaying ? "play.fill" : "pause.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(context.accent)
                        Text(music.appName.uppercased())
                            .font(context.font(8.5, .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    Text(music.title.isEmpty ? "Unknown title" : music.title)
                        .font(context.font(tall ? 15 : 12, .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Text(music.artist)
                        .font(context.font(10.5, .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            WidgetUnavailable(context: context, symbol: "music.note", message: "Nothing playing")
        }
    }
}

// MARK: - System

enum HomeMetric { case cpu, gpu, memory }

struct MetricWidget: View {
    let context: WidgetContext
    let metric: HomeMetric

    var body: some View {
        let (value, history, title, symbol, tint) = reading
        let style = context.string("style")
        Group {
            if value == nil && history.isEmpty {
                WidgetUnavailable(context: context, symbol: symbol, message: context.data.pendingText(need))
            } else if style == "graph" {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        WidgetCaption(context: context, symbol: symbol, text: title)
                        Spacer(minLength: 2)
                        Text(StatsFormat.percent(value))
                            .font(context.font(11, .semibold))
                            .monospacedDigit()
                    }
                    Sparkline(values: history, tint: tint, maxValue: 1)
                }
            } else if style == "number" {
                VStack(spacing: 2) {
                    WidgetCaption(context: context, symbol: symbol, text: title)
                    Text(StatsFormat.percent(value))
                        .font(context.font(context.isCompact ? 22 : 28, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(StatsPalette.load(value ?? 0) == StatsPalette.normal ? Theme.primaryText : StatsPalette.load(value ?? 0))
                    if let detail { Text(detail).font(context.font(8.5, .medium)).foregroundStyle(Theme.tertiaryText).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let layout = context.isCompact ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    StatRing(value: value, tint: tint, lineWidth: 4) {
                        Text(StatsFormat.percent(value))
                            .font(context.font(10, .semibold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.7)
                    }
                    .frame(width: ringSize, height: ringSize)
                    if context.isCompact {
                        Text(title)
                            .font(context.font(8.5, .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                            .fixedSize()
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(context.font(12, .semibold))
                            if let detail { Text(detail).font(context.font(9.5, .medium)).foregroundStyle(Theme.secondaryText).lineLimit(1) }
                            Sparkline(values: history, tint: tint, maxValue: 1, lineWidth: 1.2).frame(height: 16)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var need: HomeDataNeed {
        switch metric {
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory: .memory
        }
    }

    private var ringSize: CGFloat {
        context.isCompact ? min(46, max(26, context.frame.height - 14)) : min(52, max(30, context.frame.height - 4))
    }

    private var reading: (Double?, [Double], String, String, Color) {
        let data = context.data
        switch metric {
        case .cpu: return (data.cpu?.total, data.cpuHistory.values, "CPU", "cpu", context.accent)
        case .gpu: return (data.gpu?.device, data.gpuHistory.values, "GPU", "square.stack.3d.up.fill", StatsPalette.gpu)
        case .memory: return (data.memory?.usedFraction, data.memoryHistory.values, "Memory", "memorychip", StatsPalette.memory)
        }
    }

    private var detail: String? {
        let data = context.data
        switch metric {
        case .cpu: return data.cpu.map { "User \(StatsFormat.percent($0.user)) · Sys \(StatsFormat.percent($0.system))" }
        case .gpu: return data.gpu?.inUseMemory.map { "\(StatsFormat.memory($0)) in use" }
        case .memory: return data.memory.map { "\(StatsFormat.memory($0.used)) of \(StatsFormat.memory($0.total))" }
        }
    }
}

struct TemperatureWidget: View {
    let context: WidgetContext

    var body: some View {
        if let thermal = context.data.thermal {
            let status = TemperatureStatus(thermal.pressure)
            VStack(alignment: context.isCompact ? .center : .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: status.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(status.color)
                    Text(status.label)
                        .font(context.font(14, .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Text(thermal.batteryTemperature.map { "Battery \(StatsFormat.temperature($0))" } ?? "Battery temp n/a")
                    .font(context.font(9.5, .medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !context.isCompact {
                    Text("Thermal pressure: macOS's own level")
                        .font(context.font(8.5, .medium))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: context.isCompact ? .center : .leading)
        } else {
            WidgetUnavailable(context: context, symbol: "thermometer.medium", message: context.data.pendingText(.thermal))
        }
    }
}

struct NetworkWidget: View {
    let context: WidgetContext

    var body: some View {
        let network = context.data.network
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                rate("arrow.down", network?.downloadRate, StatsPalette.download)
                if !context.isCompact || context.frame.height > 60 {
                    rate("arrow.up", network?.uploadRate, StatsPalette.upload)
                }
            }
            if !context.isCompact {
                ZStack {
                    Sparkline(values: context.data.downloadHistory.values, tint: StatsPalette.download, minimumScale: 20_000, lineWidth: 1.2)
                    Sparkline(values: context.data.uploadHistory.values, tint: StatsPalette.upload, minimumScale: 20_000, lineWidth: 1.2, filled: false)
                }
            } else {
                Text(network?.interface?.displayName ?? "No connection")
                    .font(context.font(8.5, .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func rate(_ symbol: String, _ value: Double?, _ tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)).foregroundStyle(tint)
            Text(StatsFormat.rate(value))
                .font(context.font(11.5, .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

struct StorageWidget: View {
    let context: WidgetContext

    var body: some View {
        if let storage = context.data.storage {
            VStack(alignment: .leading, spacing: 4) {
                WidgetCaption(context: context, symbol: "internaldrive", text: context.isCompact ? "Free" : (storage.volumeName ?? "Disk"))
                Text(StatsFormat.file(storage.available))
                    .font(context.font(context.isCompact ? 13 : 17, .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                StatBar(value: storage.usedFraction, tint: context.accent)
                if !context.isCompact {
                    Text("free of \(StatsFormat.file(storage.total))")
                        .font(context.font(9, .medium))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            WidgetUnavailable(context: context, symbol: "internaldrive", message: context.data.pendingText(.storage))
        }
    }
}
