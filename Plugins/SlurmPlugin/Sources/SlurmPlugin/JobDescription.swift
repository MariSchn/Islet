import Foundation

/// The texts of a row.
struct JobDescription {
    var details: String
    var time: String

    init(row: JobRow, now: Date = .now) {
        let job = row.job
        let tasks = row.taskCount == 1 ? job.id : "\(job.arrayID) · \(row.taskCount) tasks"
        let nodes = job.nodes == "1" ? "1 node" : "\(job.nodes) nodes"
        var details = [tasks, job.partition, nodes]
        switch job.state {
        case .queued:
            if let reason = job.reason { details.append(reason) }
            time = job.start.flatMap { $0 > now ? "expected \(Self.clockTime($0, now: now))" : nil } ?? ""
        case .running:
            time = Self.duration(from: job.start, to: now) ?? ""
            if let limit = Self.duration(from: job.start, to: job.end) { time += " of \(limit)" }
        case .completed, .cancelled, .failed, .ended:
            let result = switch job.state {
            case .cancelled: "Cancelled"
            case .failed(let reason): reason
            case .ended: "Result unknown"
            default: "Finished"
            }
            details.append(Self.duration(from: job.start, to: job.end).map { "\(result) after \($0)" } ?? result)
            time = job.end.map { Self.age(of: $0, now: now) } ?? ""
        }
        self.details = details.joined(separator: " · ")
    }

    static func lastUpdate(_ date: Date, now: Date) -> String {
        "Updated \(age(of: date, now: now, justNow: 5))"
    }

    private static func duration(from start: Date?, to end: Date?) -> String? {
        guard let start, let end else { return nil }
        return Duration.seconds(max(end.timeIntervalSince(start), 0))
            .formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }

    private static func age(of date: Date, now: Date, justNow: TimeInterval = 60) -> String {
        guard now.timeIntervalSince(date) >= justNow else { return "just now" }
        let style = Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .narrow)
        return date.formatted(style)
    }

    private static func clockTime(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
}
