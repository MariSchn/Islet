import Foundation
import IsletTestSupport
import Testing
@testable import CalendarPlugin

@MainActor
struct CalendarSizingTests {
    private func height(highlight: Bool = false, today: Int = 0, tomorrow: Int = 0, more: Int = 0) -> CGFloat {
        func event(_ id: Int) -> CalendarEvent {
            CalendarEvent(identifier: "\(id)", title: "A", start: .now, end: .now, isAllDay: false, calendarID: "c", color: .init(red: 0, green: 0, blue: 0))
        }
        let sections = [CalendarAgenda.Section(day: .today, events: (0..<today).map(event)), .init(day: .tomorrow, events: (0..<tomorrow).map(event))]
        return CalendarPlugin.contentSize(for: CalendarAgenda(highlight: highlight ? event(0) : nil, sections: sections.filter { !$0.events.isEmpty }, moreCount: more)).height
    }

    @Test func emptyAgendaUsesTheEmptyHeight() {
        #expect(CalendarPlugin.contentSize(for: .empty) == CGSize(width: 420, height: CalendarPlugin.emptyContentHeight))
    }

    @Test func addsUpTheCards() {
        let padding: CGFloat = 24
        let highlight: CGFloat = 68
        let spacing: CGFloat = 8
        let header: CGFloat = 24
        let row: CGFloat = 46
        #expect(height(highlight: true) == padding + highlight)
        #expect(height(highlight: true, today: 2) == padding + highlight + spacing + 2 * row)
        #expect(height(today: 2) == padding + header + 2 * row)
        let twoCards = 2 * row + spacing + header + row
        #expect(height(highlight: true, today: 2, tomorrow: 1) == padding + highlight + spacing + twoCards)
        #expect(height(tomorrow: 3, more: 2) == padding + header + 3 * row + 28)
    }

    @Test func theScreenFillsTheSize() {
        typealias Fixtures = CalendarControllerTests
        let events = [(4, 9), (4, 11), (5, 8), (5, 9), (5, 10), (5, 11), (5, 12), (5, 13)].map { day, hour in
            Fixtures.event("\(day) \(hour)", from: Fixtures.date(day, hour), to: Fixtures.date(day, hour + 1))
        }
        for (count, now) in [(1, 8), (2, 8), (4, 8), (8, 8), (4, 20)] {
            let controller = Fixtures.makeController(StubCalendarSource(calendars: [Fixtures.work], events: Array(events.prefix(count))), now: Fixtures.date(4, now))
            controller.reload()
            #expect(abs(unusedHeight(of: CalendarPlugin.contentSize(for: controller.agenda), showing: CalendarScreen(controller: controller))) <= 1)
        }
    }
}
