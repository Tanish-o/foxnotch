import SwiftUI

extension FeatureID {
    static let calendar = FeatureID("calendar")
}

/// Calendar: the next event and what follows, shown only when selected.
@MainActor
final class CalendarFeature: IslandFeature {
    let id = FeatureID.calendar
    let title = "Calendar"
    let symbolName = "calendar"
    let summary = "Your next events from Apple Calendar, with a countdown. Read on your Mac only."
    let expandedContentHeight: CGFloat = 150

    let service = CalendarService()
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func activate(host: IslandHost) {
        service.daysAhead = settings.calendarDaysAhead
        service.start()
    }

    func deactivate() {
        service.stop()
    }

    func didBecomeVisible() {
        // EventKit already pushes changes (EKEventStoreChanged) and the
        // service refreshes every 5 minutes, so only reload here when the
        // setting changed or the data is over a minute old. Fetching on every
        // hover did main-thread work right as the expand animation started.
        let daysChanged = service.daysAhead != settings.calendarDaysAhead
        service.daysAhead = settings.calendarDaysAhead
        service.reloadIfStale(force: daysChanged)
    }

    func makeExpandedView() -> AnyView {
        AnyView(CalendarExpandedView(service: service))
    }
}
