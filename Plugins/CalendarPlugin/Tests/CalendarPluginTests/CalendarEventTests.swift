import Foundation
import Testing
@testable import CalendarPlugin

struct CalendarEventTests {
    @Test func countsDownToTheStartAndThenToTheEnd() {
        let end = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let start = end.addingTimeInterval(-3 * 86400)
        let event = CalendarEvent(identifier: "a", title: "Conference", start: start, end: end, isAllDay: false, calendarID: "c", color: .init(red: 0, green: 0, blue: 0))
        #expect(event.countdownText(at: start.addingTimeInterval(-79 * 60)) == "in 1h 19m")
        #expect(event.countdownText(at: end.addingTimeInterval(-30)) == "1m left")
        #expect(event.countdownText(at: end.addingTimeInterval(-90 * 60)) == "1h 30m left")
        #expect(event.countdownText(at: end.addingTimeInterval(-36 * 3600)) == "1d 12h left")
    }

    @Test func theRingEmptiesInTheHourBeforeTheStartAndDuringTheEvent() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let event = CalendarEvent(identifier: "a", title: "Sync", start: start, end: start.addingTimeInterval(1800), isAllDay: false, calendarID: "c", color: .init(red: 0, green: 0, blue: 0))
        #expect(event.remainingFraction(at: start.addingTimeInterval(-7200)) == 1)
        #expect(event.remainingFraction(at: start.addingTimeInterval(-900)) == 0.25)
        #expect(event.remainingFraction(at: start) == 1)
        #expect(event.remainingFraction(at: start.addingTimeInterval(1350)) == 0.25 + 0.5 / 30)
    }

    @Test(arguments: [
        ("Room 4.2", nil, "Room 4.2"),
        ("Bahnhofstrasse 1\n8001 Zürich", nil, "Bahnhofstrasse 1"),
        ("", "https://us02web.zoom.us/j/1", "Zoom"),
        ("https://meet.google.com/abc-defg-hij", "https://meet.google.com/abc-defg-hij", "Google Meet"),
        ("https://zoom.us/j/1; Room 4.2", "https://zoom.us/j/1", "Room 4.2"),
        ("https://zoom.us/j/1\nRoom 4.2", "https://zoom.us/j/1", "Room 4.2"),
        ("Microsoft Teams Meeting; Room 4.2", nil, "Microsoft Teams Meeting; Room 4.2"),
        ("https://video.example.com/room", nil, "video.example.com"),
        (nil, nil, nil),
    ] as [(String?, String?, String?)])
    func namesThePlaceOrTheVideoService(location: String?, link: String?, place: String?) {
        let event = CalendarEvent(identifier: "a", title: "Sync", start: .now, end: .now, isAllDay: false, calendarID: "c", color: .init(red: 0, green: 0, blue: 0), location: location, meetingURL: link.flatMap(URL.init))
        #expect(event.place == place)
    }

    @Test func showsJoinFromFifteenMinutesBeforeTheStartUntilTheEnd() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var event = CalendarEvent(identifier: "a", title: "Sync", start: start, end: start.addingTimeInterval(1800), isAllDay: false, calendarID: "c", color: .init(red: 0, green: 0, blue: 0), location: nil, meetingURL: URL(string: "https://zoom.us/j/1"))
        #expect(!event.showsJoin(at: start.addingTimeInterval(-16 * 60)))
        #expect(event.showsJoin(at: start.addingTimeInterval(-15 * 60)))
        #expect(event.showsJoin(at: start.addingTimeInterval(600)))
        #expect(!event.showsJoin(at: start.addingTimeInterval(1800)))
        #expect(event.showsJoin(at: start.addingTimeInterval(1799)))
        event.isAllDay = true
        #expect(!event.showsJoin(at: start.addingTimeInterval(600)))
        event.isAllDay = false
        event.meetingURL = nil
        #expect(!event.showsJoin(at: start))
    }
}
