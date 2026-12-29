import Foundation
import Observation
import os

/// Keeps checking the jobs on one cluster.
@MainActor
@Observable
final class ClusterMonitor: Identifiable {
    /// The queue lists ended jobs only for a few minutes, so after a longer gap Islet also asks for the history.
    private static let maxGap: TimeInterval = 60
    private static let resultAge: TimeInterval = 24 * 60 * 60
    private static let maxHistory: TimeInterval = 14 * 24 * 60 * 60

    let host: String
    /// `nil` until the cluster has answered once.
    private(set) var rows: [JobRow]?
    /// Why the last check failed.
    private(set) var error: String?
    /// Up to when the user has seen the results, by the clock of the cluster.
    private(set) var seenUntil: Date?
    /// The number of failed checks since the last successful one.
    private(set) var failures = 0

    var interval: TimeInterval {
        didSet {
            if interval != oldValue { reschedule() }
        }
    }

    @ObservationIgnored private let client: any SlurmClient
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let logger: Logger
    @ObservationIgnored private let announce: @MainActor ([JobChange]) -> Void
    @ObservationIgnored private var jobs: [SlurmJob] = []
    @ObservationIgnored private var newResults: Set<SlurmJob.ID> = []
    @ObservationIgnored private var repliedAt: Date?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private var lastSuccess: Date?

    init(
        host: String,
        client: any SlurmClient,
        interval: TimeInterval,
        seenUntil: Date? = nil,
        now: @escaping @MainActor () -> Date = { .now },
        logger: Logger = Logger(subsystem: "Islet", category: "islet.slurm"),
        announce: @escaping @MainActor ([JobChange]) -> Void = { _ in }
    ) {
        self.host = host
        self.client = client
        self.interval = interval
        self.seenUntil = seenUntil
        self.now = now
        self.logger = logger
        self.announce = announce
    }

    /// The time between two checks, longer after failures.
    var pause: TimeInterval {
        guard failures > 0 else { return interval }
        return max(interval, min(60 * pow(2, Double(failures - 1)), 900))
    }

    /// Whether the cluster stopped answering while jobs were active. One failed check can be a short interruption.
    var hasOutdatedJobs: Bool {
        failures > 1 && rows?.contains { $0.job.isActive } == true
    }

    func start() {
        guard task == nil else { return }
        schedule(after: 0)
    }

    func stop() async {
        guard let task else { return }
        self.task = nil
        task.cancel()
        await task.value
        await client.disconnect(from: host)
    }

    /// Checks now, or as soon as the last check is old enough.
    func refresh(ifOlderThan age: TimeInterval) {
        reschedule(within: age)
    }

    func markSeen() {
        guard let repliedAt else { return }
        seenUntil = repliedAt
        newResults = []
        rows = JobRow.rows(for: jobs, new: [])
    }

    func check() async {
        isChecking = true
        defer { isChecking = false }
        do {
            let queue = try await client.ask(.queue, on: host)
            let history = needsHistory(after: queue) ? try await history(at: queue.date) : []
            guard !Task.isCancelled else { return }
            update(with: queue, history: history)
            lastSuccess = now()
            failures = 0
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            failures += 1
            self.error = error.localizedDescription
            logger.error("Checking a cluster failed: \(error.localizedDescription, privacy: .private)")
        }
        lastCheck = now()
    }

    private func needsHistory(after queue: SlurmReply) -> Bool {
        guard let lastSuccess, now().timeIntervalSince(lastSuccess) <= Self.maxGap else { return true }
        let listed = Set(queue.jobs.map(\.id))
        return jobs.contains { $0.isActive && !$0.isTaskRange && !listed.contains($0.id) }
    }

    private func history(at date: Date) async throws -> [SlurmJob] {
        let unseen = seenUntil.map { date.timeIntervalSince($0) } ?? 0
        do {
            return try await client.ask(.history(seconds: Int(min(max(unseen, Self.resultAge), Self.maxHistory))), on: host).jobs
        } catch SlurmError.commandFailed(let message) {
            logger.notice("This cluster has no history: \(message, privacy: .private)")
        } catch SlurmError.slurmMissing {
            logger.notice("This cluster has no history")
        }
        return []
    }

    private func update(with queue: SlurmReply, history: [SlurmJob]) {
        let seenUntil = seenUntil ?? queue.date
        let previous = Dictionary(jobs.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let active = queue.jobs.filter(\.isActive)
        var results: [SlurmJob.ID: SlurmJob] = [:]
        for var job in jobs {
            if job.isActive {
                // Its tasks are listed one by one as soon as they run.
                guard !job.isTaskRange else { continue }
                job.state = .ended
                job.end = queue.date
            }
            results[job.id] = job
        }
        for job in history + queue.jobs where !job.isActive {
            results[job.id] = job
        }
        for job in active {
            results[job.id] = nil
        }

        let new = results.values.filter { job in
            job.state != .cancelled && previous[job.id]?.isActive ?? ((job.end ?? .distantPast) > seenUntil)
        }.map(\.id)
        newResults = newResults.filter { results[$0] != nil }.union(new)
        let recent = results.values.filter { job in
            newResults.contains(job.id) || (job.end ?? .distantPast) > queue.date.addingTimeInterval(-Self.resultAge)
        }
        let current = active + recent.sorted { $0.id < $1.id }
        let changes = rows == nil ? [] : JobChange.changes(from: jobs, to: current, new: Set(new))
        jobs = current
        rows = JobRow.rows(for: current, new: newResults)
        self.seenUntil = seenUntil
        repliedAt = queue.date
        announce(changes)
    }

    private func reschedule(within limit: TimeInterval = .infinity) {
        guard task != nil, !isChecking else { return }
        let elapsed = lastCheck.map { now().timeIntervalSince($0) } ?? .infinity
        schedule(after: max(0, min(limit, pause) - elapsed))
    }

    private func schedule(after delay: TimeInterval) {
        task?.cancel()
        task = Task { [weak self] in
            var delay = delay
            while true {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                await check()
                delay = pause
            }
        }
    }
}
