import Foundation
import Observation
import os

/// Keeps checking the jobs on one cluster.
@MainActor
@Observable
final class ClusterMonitor: Identifiable {
    /// The queue usually lists ended jobs for five minutes, so after a longer gap Islet also asks for the history.
    private static let maxGap: TimeInterval = 200
    private static let resultAge: TimeInterval = 24 * 60 * 60
    private static let maxHistory: TimeInterval = 14 * 24 * 60 * 60
    /// Slurm can record a result a little late.
    private static let historyOverlap: TimeInterval = 300

    let host: String
    /// `nil` until the cluster has answered once.
    private(set) var rows: [JobRow]?
    /// The rows that show their details.
    private(set) var expandedRows: Set<JobRow.ID> = []
    /// Whether the user opened or closed the list of earlier results since the last look.
    private var earlierChoice: Bool?
    /// When the rows were last up to date, by the clock of the Mac.
    private(set) var updatedAt: Date?
    /// Why the last check failed.
    private(set) var error: String?
    /// Up to when the user has seen the results, by the clock of the cluster.
    private(set) var seenUntil: Date?
    /// Up to when the user has removed the results, by the clock of the cluster.
    private(set) var clearedUntil: Date?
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
    /// When the user saw a new result, by the clock of the cluster.
    @ObservationIgnored private var seenAt: [SlurmJob.ID: Date] = [:]
    @ObservationIgnored private var repliedAt: Date?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var lastCheck: Date?
    /// Up to when no result is missing, by the clock of the cluster.
    @ObservationIgnored private var historyUntil: Date?
    /// When to ask for the history again after it failed or lacked a result.
    @ObservationIgnored private var historyRetry: Date?
    @ObservationIgnored private var historyFailures = 0

    init(
        host: String,
        client: any SlurmClient,
        interval: TimeInterval,
        seenUntil: Date? = nil,
        clearedUntil: Date? = nil,
        now: @escaping @MainActor () -> Date = { .now },
        logger: Logger = Logger(subsystem: "Islet", category: "islet.slurm"),
        announce: @escaping @MainActor ([JobChange]) -> Void = { _ in }
    ) {
        self.host = host
        self.client = client
        self.interval = interval
        self.seenUntil = seenUntil
        self.clearedUntil = clearedUntil
        self.now = now
        self.logger = logger
        self.announce = announce
    }

    /// The time between two checks, longer after failures.
    var pause: TimeInterval {
        failures == 0 ? interval : max(interval, Self.backOff(after: failures))
    }

    private static func backOff(after failures: Int) -> TimeInterval {
        min(60 * pow(2, Double(failures - 1)), 900)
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

    func toggleExpanded(_ id: JobRow.ID) {
        if expandedRows.remove(id) == nil {
            expandedRows.insert(id)
        }
    }

    /// The earlier results are only listed when the user wants to see them, or when there is nothing else.
    var showsEarlier: Bool {
        earlierChoice ?? rows?.allSatisfy(\.isEarlier) ?? false
    }

    func toggleEarlier() {
        earlierChoice = !showsEarlier
    }

    func clearEarlier() {
        clearedUntil = jobs.filter { !$0.isActive && !newResults.contains($0.id) }.map(seenDate).max()
        updateRows()
    }

    func markSeen() {
        guard let repliedAt else { return }
        // Nobody has seen the results that the history still lacks.
        if historyRetry == nil { seenUntil = repliedAt }
        for id in newResults { seenAt[id] = repliedAt }
        newResults = []
        earlierChoice = nil
        updateRows()
    }

    func check() async {
        isChecking = true
        defer { isChecking = false }
        do {
            let queue = try await client.ask(.queue, on: host)
            let queueArrival = now()
            let history = needsHistory(after: queue) ? await history(after: queue) : []
            guard !Task.isCancelled else { return }
            update(with: queue, history: history)
            updatedAt = queueArrival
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
        if let historyRetry { return now() >= historyRetry }
        guard let updatedAt, now().timeIntervalSince(updatedAt) <= Self.maxGap else { return true }
        return isMissingResults(from: queue.jobs)
    }

    /// Whether a known job is neither in the queue nor has a result.
    private func isMissingResults(from listed: [SlurmJob]) -> Bool {
        let ids = Set(listed.map(\.id))
        return jobs.contains { ($0.isActive && !$0.isTaskRange || $0.state == .ended) && !ids.contains($0.id) }
    }

    /// The results from the accounting, which some clusters don't have.
    private func history(after queue: SlurmReply) async -> [SlurmJob] {
        let start = historyUntil?.addingTimeInterval(-Self.historyOverlap) ?? min(seenUntil ?? queue.date, queue.date.addingTimeInterval(-Self.resultAge))
        var results: [SlurmJob] = []
        do {
            results = try await client.ask(.history(seconds: Int(min(queue.date.timeIntervalSince(start), Self.maxHistory))), on: host).jobs.filter { !$0.isActive }
            if !isMissingResults(from: queue.jobs + results) {
                historyUntil = queue.date
                historyRetry = nil
                historyFailures = 0
                return results
            }
        } catch {
            guard !Task.isCancelled else { return [] }
            logger.notice("Reading the history of a cluster failed: \(error.localizedDescription, privacy: .private)")
        }
        historyFailures += 1
        historyRetry = now().addingTimeInterval(Self.backOff(after: historyFailures))
        return results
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
                // Its start was only expected.
                if job.state == .queued { job.start = nil }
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
            guard job.state != .cancelled else { return false }
            guard let known = previous[job.id] else { return (job.end ?? .distantPast) > seenUntil }
            // The history can have the result of a job that ended earlier.
            return known.isActive || known.state == .ended && job.state != .ended
        }.map(\.id)
        newResults = newResults.union(new).filter { results[$0].map { $0.state != .cancelled } ?? false }
        let recent = results.values.filter { job in
            newResults.contains(job.id) || seenDate(of: job) > queue.date.addingTimeInterval(-Self.resultAge)
        }
        seenAt = seenAt.filter { results[$0.key] != nil }
        let current = active + recent.sorted { $0.id < $1.id }
        let changes = rows == nil ? [] : JobChange.changes(from: jobs, to: current, new: Set(new))
        jobs = current
        updateRows()
        self.seenUntil = seenUntil
        repliedAt = queue.date
        announce(changes)
    }

    /// Leaves out the seen results that the user has cleared, and those of jobs that were submitted again under the same name.
    private func updateRows() {
        let lastSubmitted = Dictionary(jobs.map { ($0.name, $0.submitted ?? .distantPast) }, uniquingKeysWith: max)
        let shown = jobs.filter { job in
            guard !job.isActive, !newResults.contains(job.id) else { return true }
            return seenDate(of: job) > clearedUntil ?? .distantPast && job.end ?? .distantPast >= lastSubmitted[job.name] ?? .distantPast
        }
        rows = JobRow.rows(for: shown, new: newResults)
    }

    /// Results from before the last launch were seen some time after they ended.
    private func seenDate(of job: SlurmJob) -> Date {
        seenAt[job.id] ?? job.end ?? .distantPast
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
