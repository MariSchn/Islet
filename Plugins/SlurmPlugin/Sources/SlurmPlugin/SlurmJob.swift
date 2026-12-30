import Foundation

struct SlurmJob: Sendable, Equatable, Identifiable {
    enum State: Sendable, Hashable {
        case queued
        case running
        case completed
        case cancelled
        /// With what went wrong.
        case failed(String)
        /// No longer in the queue, and the result is unknown.
        case ended
    }

    var id: String
    var name: String
    var state: State
    var submitted: Date?
    /// While the job is queued, when Slurm expects it to start.
    var start: Date?
    /// While the job is running, when it reaches its time limit.
    var end: Date?
    var nodes: String
    var partition: String
    /// Only known while the queue lists the job.
    var timeLimit: TimeInterval?
    /// Why the job is queued.
    var reason: String?

    var isActive: Bool {
        state == .queued || state == .running
    }

    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    /// The ID of the job, or of the job array that the task belongs to.
    var arrayID: String {
        String(id.prefix { $0 != "_" })
    }

    /// Slurm lists the queued tasks of a job array as one job, such as `123_[0-4]`.
    var isTaskRange: Bool {
        id.contains("[")
    }

    var taskCount: Int {
        guard isTaskRange else { return 1 }
        let ranges = id.drop { $0 != "[" }.dropFirst().prefix { $0 != "]" && $0 != "%" }
        return ranges.split(separator: ",").reduce(0) { count, range in
            // `task`, `first-last` or `first-last:step`
            let numbers = range.split { $0 == "-" || $0 == ":" }.compactMap { Int($0) }
            guard numbers.count > 1 else { return count + 1 }
            return count + (numbers[1] - numbers[0]) / (numbers.count > 2 ? max(numbers[2], 1) : 1) + 1
        }
    }
}

extension SlurmJob.State {
    /// `nil` for jobs that run on another cluster of a federation.
    init?(slurmState: Substring) {
        // `sacct` adds who cancelled a job: `CANCELLED by 1000`.
        switch slurmState.prefix(while: { $0 != " " }) {
        case "PENDING", "EXPEDITING", "REQUEUED", "REQUEUE_HOLD", "REQUEUE_FED", "RESV_DEL_HOLD", "SPECIAL_EXIT": self = .queued
        case "COMPLETED": self = .completed
        case "CANCELLED": self = .cancelled
        case "FAILED", "LAUNCH_FAILED", "RECONFIG_FAIL": self = .failed("Failed")
        case "TIMEOUT": self = .failed("Time limit reached")
        case "OUT_OF_MEMORY": self = .failed("Out of memory")
        case "NODE_FAIL", "BOOT_FAIL": self = .failed("Node failed")
        case "DEADLINE": self = .failed("Deadline reached")
        case "PREEMPTED": self = .failed("Preempted")
        case "REVOKED": return nil
        default: self = .running
        }
    }
}
