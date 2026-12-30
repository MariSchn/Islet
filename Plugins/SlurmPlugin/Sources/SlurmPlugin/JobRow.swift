import Foundation

/// What the screen shows as one row: a job, or the tasks of a job array that are in the same state.
struct JobRow: Sendable, Equatable, Identifiable {
    struct ID: Hashable, Sendable {
        var arrayID: String
        var state: SlurmJob.State
        var isNew: Bool
    }

    /// The first job of the row.
    var job: SlurmJob
    var taskCount: Int
    /// Ended since the user last looked.
    var isNew: Bool

    var id: ID {
        ID(arrayID: job.arrayID, state: job.state, isNew: isNew)
    }

    /// A result that the user has seen.
    var isEarlier: Bool {
        !isNew && !job.isActive
    }

    /// New failures come first, then other new results, running jobs, queued jobs and earlier results.
    static func rows(for jobs: [SlurmJob], new: Set<SlurmJob.ID>) -> [JobRow] {
        let sorted = jobs.enumerated()
            .map { index, job in
                let row = JobRow(job: job, taskCount: job.taskCount, isNew: new.contains(job.id))
                return (row: row, position: (row.group, row.time, index))
            }
            .sorted { $0.position < $1.position }
        var rows: [JobRow] = []
        var indices: [ID: Int] = [:]
        for (row, _) in sorted {
            if let index = indices[row.id] {
                rows[index].taskCount += row.taskCount
            } else {
                indices[row.id] = rows.count
                rows.append(row)
            }
        }
        return rows
    }

    private var group: Int {
        switch job.state {
        case .failed where isNew: 0
        case .running: 2
        case .queued: 3
        default: isEarlier ? 4 : 1
        }
    }

    /// Active jobs are sorted by when they start, and results by the latest first.
    private var time: TimeInterval {
        job.isActive ? job.start?.timeIntervalSince1970 ?? .infinity : -(job.end?.timeIntervalSince1970 ?? 0)
    }
}

/// How many jobs there are, counting each task of a job array.
struct JobCounts: Equatable {
    var failed = 0
    var running = 0
    var queued = 0
    var finished = 0
    var cancelled = 0
    /// Ended with an unknown result.
    var ended = 0

    init(_ rows: some Sequence<JobRow>) {
        for row in rows {
            switch row.job.state {
            case .failed: failed += row.taskCount
            case .running: running += row.taskCount
            case .queued: queued += row.taskCount
            case .completed: finished += row.taskCount
            case .cancelled: cancelled += row.taskCount
            case .ended: ended += row.taskCount
            }
        }
    }

    var text: String {
        [(failed, "failed"), (running, "running"), (queued, "queued"), (finished, "finished"), (cancelled, "cancelled"), (ended, "ended")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: " · ")
    }
}
