import SwiftUI

struct CalendarExpandedView: View {
    let service: CalendarService

    var body: some View {
        switch service.status {
        case .granted:
            if let next = service.nextEvent {
                TimelineView(.everyMinute) { context in
                    HStack(alignment: .top, spacing: 14) {
                        NextEventCard(event: next, now: context.date)
                            .onTapGesture { service.openCalendarApp() }
                        UpcomingList(events: Array(service.otherEvents.prefix(3)), now: context.date)
                    }
                }
            } else {
                IslandMessageView(
                    symbol: "calendar",
                    title: "Nothing coming up",
                    message: "No events in your calendars for the next few days."
                )
            }
        case .notDetermined:
            IslandMessageView(
                symbol: "calendar.badge.plus",
                title: "See your next event here",
                message: service.lastError ?? "FOXNOTCH reads your calendars on this Mac only.",
                actionTitle: "Allow Access"
            ) { service.requestAccess() }
        case .denied:
            IslandMessageView(
                symbol: "calendar.badge.exclamationmark",
                title: "Calendar access is off",
                message: "Allow FOXNOTCH in System Settings › Privacy & Security › Calendars.",
                actionTitle: "Open Settings"
            ) { Permissions.openCalendarSettings() }
        case .limited:
            IslandMessageView(
                symbol: "calendar.badge.exclamationmark",
                title: "Full calendar access needed",
                message: "FOXNOTCH has write-only access. Switch to Full Access in System Settings › Privacy & Security › Calendars.",
                actionTitle: "Open Settings"
            ) { Permissions.openCalendarSettings() }
        }
    }
}

private struct NextEventCard: View {
    let event: CalendarEvent
    let now: Date

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.color)
                .frame(width: 4)
                .islandGlow(RoundedRectangle(cornerRadius: 2), color: event.color, radius: 4, opacity: 0.8)
            VStack(alignment: .leading, spacing: 5) {
                Text(CalendarFormat.countdown(for: event, now: now))
                    .font(.system(size: 10.5, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.purpleLight)
                Text(event.title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(2)
                Text(CalendarFormat.timeRange(for: event, now: now))
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                if let location = event.location {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.purple.opacity(0.35), lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .help("Open Calendar")
        .accessibilityElement(children: .combine)
    }
}

private struct UpcomingList: View {
    let events: [CalendarEvent]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Later")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.tertiaryText)
                .textCase(.uppercase)
            if events.isEmpty {
                Text("Nothing else scheduled")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.tertiaryText)
            }
            ForEach(events) { event in
                HStack(spacing: 8) {
                    Circle().fill(event.color).frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(event.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.primaryText)
                        Text(CalendarFormat.shortTime(for: event, now: now))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 190, alignment: .leading)
        .padding(.top, 4)
    }
}

/// Date formatting for calendar views.
enum CalendarFormat {
    static func countdown(for event: CalendarEvent, now: Date) -> String {
        if event.isAllDay {
            return Calendar.current.isDateInToday(event.start) || event.isHappening(at: now) ? "All day today" : "All day · \(dayName(event.start, now: now))"
        }
        if event.isHappening(at: now) {
            return "Now · \(duration(event.end.timeIntervalSince(now))) left"
        }
        let until = event.start.timeIntervalSince(now)
        if until < 60 { return "Starting now" }
        if until < 24 * 3600 { return "In \(duration(until))" }
        return dayName(event.start, now: now)
    }

    static func timeRange(for event: CalendarEvent, now: Date) -> String {
        let day = dayName(event.start, now: now)
        if event.isAllDay { return day }
        let time = event.start.formatted(date: .omitted, time: .shortened)
            + " – " + event.end.formatted(date: .omitted, time: .shortened)
        return "\(day), \(time)"
    }

    static func shortTime(for event: CalendarEvent, now: Date) -> String {
        let day = dayName(event.start, now: now)
        if event.isAllDay { return "\(day) · All day" }
        return "\(day) · \(event.start.formatted(date: .omitted, time: .shortened))"
    }

    static func dayName(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    /// "45 min", "1 h 20 min", "3 h".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}
