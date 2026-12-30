import Foundation

/// The texts of a row.
struct JobDescription {
    struct Detail: Equatable {
        var title: String
        var value: String
    }

    var status: String
    /// How long until the job starts or has to end, or else how long it has been waiting, running or over.
    var time: String
    /// Whether `time` counts down.
    var isUpcoming = false
    /// What only the expanded row shows, in two lines.
    var details: [[Detail]]

    init(row: JobRow, now: Date = .now) {
        let job = row.job
        func clockTime(_ date: Date?) -> String? {
            date.map { Self.clockTime($0, now: now) }
        }
        let times: [Detail]
        switch job.state {
        case .queued:
            status = Self.queueStatus(for: job.reason)
            let start = job.start.flatMap { $0 > now ? $0 : nil }
            if let start {
                time = "starts in ~\(Self.duration(from: now, to: max(start, now + 60)))"
                isUpcoming = true
            } else {
                time = job.submitted.map { "queued for \(Self.duration(from: $0, to: now))" } ?? ""
            }
            times = [
                Detail(title: "Queued", value: clockTime(job.submitted) ?? "–"),
                Detail(title: "Expected start", value: clockTime(start) ?? "No estimate yet"),
                Detail(title: "Time limit", value: job.timeLimit.map { Self.duration(from: now, to: now + $0) } ?? "None"),
            ]
        case .running:
            let elapsed = job.start.map { Self.duration(from: $0, to: now) }
            if let elapsed, let start = job.start, let end = job.end {
                status = "\(elapsed) of \(Self.duration(from: start, to: end))"
                time = "\(Self.duration(from: now, to: end)) left"
                isUpcoming = true
            } else {
                status = "Running"
                time = elapsed.map { "for \($0)" } ?? ""
            }
            times = [
                Detail(title: "Started", value: clockTime(job.start) ?? "–"),
                Detail(title: "Ends by", value: clockTime(job.end) ?? "No limit"),
            ]
        case .completed, .cancelled, .failed, .ended:
            let result = switch job.state {
            case .cancelled: "Cancelled"
            case .failed(let reason): reason
            case .ended: "Result unknown"
            default: "Finished"
            }
            status = if let start = job.start, let end = job.end {
                "\(result) after \(Self.duration(from: start, to: end))"
            } else {
                result
            }
            time = job.end.map { Self.age(of: $0, now: now) } ?? ""
            times = [
                Detail(title: "Started", value: clockTime(job.start) ?? "–"),
                Detail(title: "Ended", value: clockTime(job.end) ?? "–"),
            ]
        }
        details = [times, [
            Detail(title: "Job ID", value: row.taskCount == 1 ? job.id : "\(job.arrayID) · \(row.taskCount) tasks"),
            Detail(title: "Partition", value: job.partition),
            Detail(title: "Nodes", value: job.nodes),
        ]]
    }

    static func lastUpdate(_ date: Date, now: Date) -> String {
        "Updated \(age(of: date, now: now, justNow: 5))"
    }

    private static func queueStatus(for reason: String?) -> String {
        switch reason {
        case nil: "Waiting"
        case "Resources": "Waiting for resources"
        case "Priority": "Waiting for its turn"
        case "Dependency": "Waiting for another job"
        case "DependencyNeverSatisfied": "The job it waits for failed"
        case "BeginTime": "Waiting for its start time"
        case "JobArrayTaskLimit": "Waiting for other tasks"
        case "JobHeldUser": "On hold"
        case "JobHeldAdmin": "Held by an administrator"
        case let reason?: "Waiting · \(reason)"
        }
    }

    private static func duration(from start: Date, to end: Date) -> String {
        Duration.seconds(max(end.timeIntervalSince(start), 0))
            .formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }

    private static func age(of date: Date, now: Date, justNow: TimeInterval = 60) -> String {
        guard now.timeIntervalSince(date) >= justNow else { return "just now" }
        let style = Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .narrow)
        return date.formatted(style)
    }

    private static func clockTime(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day {
        case 0: return time
        case -1: return "Yesterday, \(time)"
        case 1: return "Tomorrow, \(time)"
        default: return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        }
    }
}
