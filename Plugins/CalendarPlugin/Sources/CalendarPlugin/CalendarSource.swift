import Foundation
import SwiftUI

enum CalendarAuthorization: Sendable, Equatable {
    case notDetermined
    case denied
    case restricted
    case fullAccess
}

struct CalendarInfo: Sendable, Equatable, Identifiable {
    let id: String
    var title: String
    var accountID: String
    var account: String
    var color: Color.Resolved
}

struct CalendarEvent: Sendable, Equatable, Identifiable {
    let identifier: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarID: String
    var color: Color.Resolved
    var location: String?
    var meetingURL: URL? = nil

    static let joinLeadTime: TimeInterval = 15 * 60

    var id: String {
        "\(identifier)@\(start.timeIntervalSinceReferenceDate)"
    }

    func isInProgress(at now: Date) -> Bool {
        !isAllDay && start <= now && now < end
    }

    func showsJoin(at now: Date) -> Bool {
        meetingURL != nil && !isAllDay && now < end && start.timeIntervalSince(now) <= Self.joinLeadTime
    }

    var displayTitle: String { title.isEmpty ? "Untitled" : title }

    /// The room or address, or else the video service or website of the link.
    var place: String? {
        let location = (location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = location.split(whereSeparator: \.isNewline).map { line in
            line.split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.lowercased().hasPrefix("https://") }
                .joined(separator: "; ")
        }
        return lines.first { !$0.isEmpty } ?? meetingURL.flatMap(meetingService) ?? URL(string: location)?.host()
    }

    /// The time until it ends, or until it starts.
    func countdown(at now: Date) -> Duration {
        let date = isInProgress(at: now) ? end : start
        return .seconds((date.timeIntervalSince(now) / 60).rounded(.up) * 60)
    }

    func countdownText(at now: Date) -> String {
        let text = countdown(at: now).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
        return isInProgress(at: now) ? "\(text) left" : "in \(text)"
    }

    /// The share of the event that is left, or of the last hour before it starts.
    func remainingFraction(at now: Date) -> Double {
        let total = isInProgress(at: now) ? end.timeIntervalSince(start) : 3600
        return min(countdown(at: now) / .seconds(total), 1)
    }
}

@MainActor
protocol CalendarSource: AnyObject {
    var authorization: CalendarAuthorization { get }
    func requestAccess() async throws -> Bool
    func calendars() -> [CalendarInfo]
    func events(from start: Date, to end: Date, calendarIDs: Set<String>) -> [CalendarEvent]
    func changes() -> AsyncStream<Void>
}
