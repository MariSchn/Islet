import Foundation

struct CalendarAgenda: Equatable {
    enum Day: Equatable {
        case today
        case tomorrow

        var title: String {
            switch self {
            case .today: "Today"
            case .tomorrow: "Tomorrow"
            }
        }
    }

    struct Section: Equatable, Identifiable {
        let day: Day
        var events: [CalendarEvent]

        var id: Day { day }
    }

    static let empty = CalendarAgenda(highlight: nil, sections: [], moreCount: 0)

    /// The event that runs now or starts next today.
    var highlight: CalendarEvent?
    /// The other events.
    var sections: [Section]
    var moreCount: Int

    init(highlight: CalendarEvent?, sections: [Section], moreCount: Int) {
        self.highlight = highlight
        self.sections = sections
        self.moreCount = moreCount
    }

    init(events: [CalendarEvent], now: Date, calendar: Calendar, limit: Int) {
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let endOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfTomorrow) ?? startOfTomorrow
        let sorted = events
            .filter { $0.end > now && $0.start < endOfTomorrow }
            .sorted { lhs, rhs in
                let lhsDay = lhs.start < startOfTomorrow ? 0 : 1
                let rhsDay = rhs.start < startOfTomorrow ? 0 : 1
                if lhsDay != rhsDay { return lhsDay < rhsDay }
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.title < rhs.title
            }
        // An event over several days would hide what comes next.
        let candidates = sorted.filter { !$0.isAllDay && $0.end.timeIntervalSince($0.start) < 24 * 3600 }
        let running = candidates.filter { $0.isInProgress(at: now) }.min { $0.end < $1.end }
        highlight = running ?? candidates.first { $0.start < startOfTomorrow }
        let others = sorted.filter { [highlight] in $0.id != highlight?.id }
        let visible = others.prefix(highlight == nil ? limit : limit - 1)
        let today = visible.filter { $0.start < startOfTomorrow }
        let tomorrow = visible.filter { $0.start >= startOfTomorrow }
        sections = [Section(day: .today, events: today), Section(day: .tomorrow, events: tomorrow)].filter { !$0.events.isEmpty }
        moreCount = others.count - visible.count
    }

    /// The events below the highlighted one are obviously today's.
    func showsHeader(of section: Section) -> Bool {
        section.day == .tomorrow || highlight == nil
    }
}
