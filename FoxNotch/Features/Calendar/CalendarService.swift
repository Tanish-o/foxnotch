import AppKit
import EventKit
import Observation
import SwiftUI

/// A calendar event, copied out of EventKit so views never hold `EKEvent`.
struct CalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarTitle: String
    let color: Color
    let location: String?

    func isHappening(at date: Date) -> Bool { start <= date && date < end }
}

/// Reads upcoming events from the user's calendars with EventKit.
/// Everything stays on the Mac: events are read on demand and kept in memory.
@MainActor
@Observable
final class CalendarService {
    private(set) var status: Permissions.Status = Permissions.calendar
    private(set) var events: [CalendarEvent] = []
    /// True when nothing falls in the chosen window and `events` holds the
    /// next events further ahead instead.
    private(set) var eventsAreBeyondWindow = false
    private(set) var lastError: String?

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored var daysAhead: Int = 7
    @ObservationIgnored private var lastReload: Date = .distantPast

    func start() {
        status = Permissions.calendar
        observers.append(NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        // Drop events that have ended, and pick up the next day's events.
        let timer = Timer(timeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
        reload()
        logDiagnostics()
    }

    /// Logs counts only (no titles or event details) so calendar problems
    /// can be diagnosed from Console without exposing personal data.
    private func logDiagnostics() {
        guard Permissions.calendar == .granted else {
            Log.calendar.notice("Calendar diagnostics: access status \(String(describing: Permissions.calendar), privacy: .public)")
            return
        }
        let now = Date()
        let calendars = store.calendars(for: .event)
        for calendar in calendars {
            let past = store.events(matching: store.predicateForEvents(withStart: now.addingTimeInterval(-30 * 86400), end: now, calendars: [calendar])).count
            let next = store.events(matching: store.predicateForEvents(withStart: now, end: now.addingTimeInterval(60 * 86400), calendars: [calendar])).count
            Log.calendar.notice("Calendar diagnostics: source type \(calendar.source?.sourceType.rawValue ?? -1), type \(calendar.type.rawValue), past 30 d: \(past), next 60 d: \(next)")
        }
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        refreshTimer?.invalidate()
        refreshTimer = nil
        events = []
    }

    /// Shows the system Calendar prompt. Only asked when the user opens the
    /// Calendar view and presses "Allow", never at launch.
    func requestAccess() {
        Task {
            NSApp.activate()
            do {
                let granted = try await store.requestFullAccessToEvents()
                lastError = nil
                if granted {
                    // Refresh EventKit's cached sources/calendars after a new grant.
                    store.reset()
                }
                Log.calendar.info("Calendar access request completed: granted=\(granted)")
            } catch {
                lastError = error.localizedDescription
                Log.calendar.error("Calendar access request failed: \(error.localizedDescription, privacy: .public)")
            }
            status = Permissions.calendar
            reload()
        }
    }

    /// How far ahead to look when the chosen window has no events.
    static let fallbackDays = 60

    /// Upcoming, not cancelled events, soonest first; timed events before
    /// all-day events that start at the same moment.
    private func fetch(from start: Date, to end: Date, now: Date) -> [EKEvent] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { $0.endDate > now && $0.status != .canceled }
            .sorted { lhs, rhs in
                if lhs.startDate == rhs.startDate { return !lhs.isAllDay && rhs.isAllDay }
                return lhs.startDate < rhs.startDate
            }
            .prefix(20)
            .map { $0 }
    }

    /// Reloads if forced, if access changed, or if the last reload is older
    /// than a minute.
    func reloadIfStale(force: Bool = false) {
        if force || status != Permissions.calendar || Date().timeIntervalSince(lastReload) > 60 {
            reload()
        }
    }

    func reload() {
        lastReload = .now
        let previousStatus = status
        status = Permissions.calendar
        guard status == .granted else {
            events = []
            Log.calendar.debug("Calendar reload skipped; status=\(String(describing: self.status), privacy: .public)")
            return
        }
        if previousStatus != .granted {
            store.reset()
        }
        lastError = nil

        let now = Date()
        let startOfToday = Calendar.current.startOfDay(for: now)
        // Today plus the next `daysAhead` whole days.
        guard let end = Calendar.current.date(byAdding: .day, value: max(1, daysAhead) + 1, to: startOfToday),
              let fallbackEnd = Calendar.current.date(byAdding: .day, value: Self.fallbackDays, to: startOfToday)
        else { return }

        let calendars = store.calendars(for: .event)
        var matched = fetch(from: startOfToday, to: end, now: now)
        var isBeyondWindow = false
        if matched.isEmpty, fallbackEnd > end {
            // Nothing in the chosen window: show the next real events instead
            // of an empty island, and say how far away they are.
            matched = Array(fetch(from: end, to: fallbackEnd, now: now).prefix(4))
            isBeyondWindow = !matched.isEmpty
        }
        let found = matched.map { event in
                CalendarEvent(
                    id: event.calendarItemIdentifier + "\(event.startDate.timeIntervalSince1970)",
                    title: event.title?.isEmpty == false ? event.title : "Untitled event",
                    start: event.startDate,
                    end: event.endDate,
                    isAllDay: event.isAllDay,
                    calendarTitle: event.calendar?.title ?? "",
                    color: Color(nsColor: event.calendar?.color ?? .systemPurple),
                    location: event.location?.isEmpty == false ? event.location : nil
                )
            }
        if eventsAreBeyondWindow != isBeyondWindow { eventsAreBeyondWindow = isBeyondWindow }
        let list = Array(found)
        Log.calendar.info("Calendar reloaded: \(calendars.count) calendars, \(list.count) upcoming, beyond window: \(isBeyondWindow)")
        if list != events { events = list }
    }

    #if DEBUG
    /// Debug snapshots only.
    func debugInject(events: [CalendarEvent]) {
        status = .granted
        self.events = events
    }
    #endif

    /// The event to feature: the next timed event, or else the next all-day one.
    var nextEvent: CalendarEvent? {
        events.first { !$0.isAllDay } ?? events.first
    }

    var otherEvents: [CalendarEvent] {
        guard let next = nextEvent else { return [] }
        return events.filter { $0.id != next.id }
    }

    func openCalendarApp(at date: Date? = nil) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }
}
