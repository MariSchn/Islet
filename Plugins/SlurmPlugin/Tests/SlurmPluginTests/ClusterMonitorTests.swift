import Foundation
import IsletTestSupport
import Testing
@testable import SlurmPlugin

@MainActor
struct ClusterMonitorTests {
    /// The clock of the Mac.
    final class Clock {
        var now = date(0)
    }

    private let clock = Clock()

    private func makeMonitor(_ client: any SlurmClient, interval: TimeInterval = 1000, seenUntil: Date? = nil, announce: @escaping @MainActor ([JobChange]) -> Void = { _ in }) -> ClusterMonitor {
        ClusterMonitor(host: "cluster", client: client, interval: interval, seenUntil: seenUntil, now: { [clock] in clock.now }, announce: announce)
    }

    /// Checks the fake cluster at each time, and returns what the notch shows and announces.
    private func follow(_ cluster: FakeCluster, with monitor: ClusterMonitor, at seconds: Int) async throws -> [String] {
        try cluster.setTime(start + seconds)
        clock.now = date(seconds)
        await monitor.check()
        #expect(monitor.error == nil)
        return (monitor.rows ?? []).map { "\($0.job.id) ×\($0.taskCount) \($0.job.state)\($0.isNew ? " new" : "")" }
    }

    @Test func followsAJobUntilItsResult() async throws {
        let cluster = try FakeCluster(jobs: ["41|\(start)|\(start + 60)|300|3600|OUT_OF_MEMORY|1|normal|Priority|train"], time: start)
        var announced: [String] = []
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, socketFolder: cluster.folder)) { announced += $0.compactMap { JobChange.announcement(for: [$0])?.text } }

        #expect(try await follow(cluster, with: monitor, at: 0) == ["41 ×1 queued"])
        #expect(announced.isEmpty)
        #expect(try await follow(cluster, with: monitor, at: 60) == ["41 ×1 running"])
        #expect(announced == ["Started: train"])
        #expect(try await follow(cluster, with: monitor, at: 120) == ["41 ×1 running"])
        #expect(try await follow(cluster, with: monitor, at: 360) == ["41 ×1 failed(\"Out of memory\") new"])
        #expect(announced == ["Started: train", "Out of memory: train"])

        // Slurm has removed it from the queue by now.
        #expect(try await follow(cluster, with: monitor, at: 3600) == ["41 ×1 failed(\"Out of memory\") new"])
        monitor.markSeen()
        #expect(monitor.rows?.first?.isNew == false)
        #expect(try await follow(cluster, with: monitor, at: 3660) == ["41 ×1 failed(\"Out of memory\")"])
        #expect(try await follow(cluster, with: monitor, at: 360 + 24 * 3600) == [])
        #expect(announced.count == 2)
    }

    @Test func aJobArrayIsAnnouncedOnce() async throws {
        let cluster = try FakeCluster(jobs: (0..<4).map { task in
            "42_\(task)|\(start)|\(start + 100 * (task + 1))|100|3600|\(task == 1 || task == 2 ? "FAILED" : "COMPLETED")|1|normal|JobArrayTaskLimit|sweep"
        }, time: start)
        var announced: [String] = []
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, socketFolder: cluster.folder)) { announced += $0.compactMap { JobChange.announcement(for: [$0])?.text } }

        #expect(try await follow(cluster, with: monitor, at: 0) == ["42_[0-3] ×4 queued"])
        #expect(try await follow(cluster, with: monitor, at: 100) == ["42_0 ×1 running", "42_[1-3] ×3 queued"])
        #expect(try await follow(cluster, with: monitor, at: 200) == ["42_0 ×1 completed new", "42_1 ×1 running", "42_[2-3] ×2 queued"])
        #expect(announced == ["Started: sweep"])
        #expect(try await follow(cluster, with: monitor, at: 300) == ["42_1 ×1 failed(\"Failed\") new", "42_0 ×1 completed new", "42_2 ×1 running", "42_[3] ×1 queued"])
        #expect(try await follow(cluster, with: monitor, at: 400) == ["42_2 ×2 failed(\"Failed\") new", "42_0 ×1 completed new", "42_3 ×1 running"])
        #expect(announced == ["Started: sweep", "Failed: sweep"])
        #expect(try await follow(cluster, with: monitor, at: 500) == ["42_2 ×2 failed(\"Failed\") new", "42_3 ×2 completed new"])
        #expect(announced == ["Started: sweep", "Failed: sweep", "Finished: sweep"])
    }

    @Test func findsWhatEndedDuringALongGap() async throws {
        let cluster = try FakeCluster(jobs: [
            "41|\(start)|\(start)|600|3600|COMPLETED|1|normal|Priority|known",
            "42|\(start + 1000)|\(start + 1000)|600|3600|TIMEOUT|1|normal|Priority|unknown",
        ], time: start)
        var announced: [JobChange] = []
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, socketFolder: cluster.folder)) { announced = $0 }
        _ = try await follow(cluster, with: monitor, at: 0)

        #expect(try await follow(cluster, with: monitor, at: 7200) == ["42 ×1 failed(\"Time limit reached\") new", "41 ×1 completed new"])
        #expect(JobChange.announcement(for: announced)?.text == "1 failed, 1 finished")
    }

    @Test func withoutAHistoryTheResultIsUnknown() async throws {
        let cluster = try FakeCluster(jobs: ["41|\(start)|\(start)|600|3600|COMPLETED|1|normal|Priority|train"], time: start)
        try cluster.write("Slurm accounting storage is disabled\n", to: "sacct.error")
        var announced: [JobChange] = []
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, socketFolder: cluster.folder)) { announced = $0 }
        #expect(try await follow(cluster, with: monitor, at: 0) == ["41 ×1 running"])
        #expect(try await follow(cluster, with: monitor, at: 7200) == ["41 ×1 ended new"])
        #expect(JobChange.announcement(for: announced)?.text == "Ended: train")
    }

    @Test func afterALaunchOnlyResultsSinceTheLastLookAreNew() async throws {
        let jobs = [job("41", .completed, start: -900, end: -600), job("42", .failed("Failed"), start: -900, end: -100)]
        let client = StubSlurmClient(history: .success(reply(jobs)))
        var announcements = 0
        let monitor = makeMonitor(client, seenUntil: date(-300)) { _ in announcements += 1 }
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [true, false])
        #expect(monitor.rows?.map(\.job.id) == ["42", "41"])
        #expect(monitor.seenUntil == date(-300))

        // Everything that happened before a cluster was added is old.
        let added = makeMonitor(client)
        await added.check()
        #expect(added.rows?.map(\.isNew) == [false, false])
        #expect(added.seenUntil == date(0))
    }

    @Test func asksForTheHistoryOnlyWhenTheQueueIsNotEnough() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running), job("42_[0-3]", .queued)])))
        let monitor = makeMonitor(client, seenUntil: date(-3 * 24 * 3600))
        await monitor.check()
        #expect(client.queries == [.queue, .history(seconds: 3 * 24 * 3600)])

        clock.now = date(15)
        client.setQueue(.success(reply(at: 15, [job("41", .running), job("42_0", .running), job("42_1", .running)])))
        await monitor.check()
        #expect(client.queries.count == 3)

        clock.now = date(30)
        client.setQueue(.success(reply(at: 30, [job("42_0", .running), job("42_1", .running)])))
        await monitor.check()
        #expect(client.queries.count == 5)

        clock.now = date(120)
        await monitor.check()
        #expect(client.queries.count == 7)
        monitor.markSeen()
        clock.now = date(240)
        await monitor.check()
        #expect(client.queries.last == .history(seconds: 24 * 3600))
    }

    @Test func aRequeuedJobIsNoLongerAResult() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running)])))
        let monitor = makeMonitor(client)
        await monitor.check()
        client.setQueue(.success(reply(at: 10, [job("41", .failed("Node failed"), end: 5)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [true])
        client.setQueue(.success(reply(at: 20, [job("41", .queued)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.job.state) == [.queued])
        client.setQueue(.success(reply(at: 30, [job("41", .failed("Node failed"), end: 25)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [true])
    }

    @Test func cancelledJobsAreNotNewResults() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running), job("42_[0-3]", .queued)])))
        var announced: [JobChange] = []
        let monitor = makeMonitor(client) { announced += $0 }
        await monitor.check()
        client.setQueue(.success(reply(at: 10, [job("41", .cancelled, end: 5), job("42_[0-3]", .cancelled, end: 5)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [false, false])
        #expect(announced.isEmpty)
    }

    @Test func afterAFailureItKeepsTheJobsAndChecksLessOften() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running)])))
        let monitor = makeMonitor(client, interval: 15)
        await monitor.check()
        #expect(monitor.pause == 15)

        client.setQueue(.failure(.timedOut))
        var pauses: [TimeInterval] = []
        for _ in 0..<6 {
            await monitor.check()
            pauses.append(monitor.pause)
        }
        #expect(pauses == [60, 120, 240, 480, 900, 900])
        #expect(monitor.error == SlurmError.timedOut.localizedDescription)
        #expect(monitor.rows?.map(\.job.id) == ["41"])
        monitor.interval = 3600
        #expect(monitor.pause == 3600)

        client.setQueue(.success(reply(at: 10)))
        monitor.interval = 15
        await monitor.check()
        #expect(monitor.error == nil)
        #expect(monitor.pause == 15)
    }

    @Test func aLostConnectionWhileReadingTheHistoryIsNotAResult() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running)])))
        let monitor = makeMonitor(client)
        await monitor.check()
        client.setQueue(.success(reply(at: 10)))
        client.setHistory(.failure(.connectionFailed("Broken pipe")))
        await monitor.check()
        #expect(monitor.error == "Broken pipe")
        #expect(monitor.rows?.map(\.job.state) == [.running])

        client.setHistory(.success(reply(at: 20, [job("41", .completed, end: 8)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.job.state) == [.completed])
        #expect(monitor.rows?.map(\.isNew) == [true])
    }

    @Test func keepsCheckingUntilItStops() async throws {
        let client = StubSlurmClient()
        let monitor = makeMonitor(client, interval: 0.005)
        monitor.start()
        try await waitUntil { client.queries.count > 5 }
        await monitor.stop()
        #expect(client.disconnected == ["cluster"])
        let queries = client.queries.count
        try await Task.sleep(for: .milliseconds(50))
        #expect(client.queries.count == queries)
    }

    @Test func aShorterIntervalAppliesRightAway() async throws {
        let client = StubSlurmClient()
        let monitor = makeMonitor(client)
        monitor.start()
        try await waitUntil { monitor.rows != nil }
        clock.now = date(30)
        monitor.interval = 20
        try await waitUntil { client.queries.count > 2 }
        await monitor.stop()
    }

    @Test func refreshingWaitsUntilTheLastCheckIsOldEnough() async throws {
        let client = StubSlurmClient()
        let monitor = makeMonitor(client)
        monitor.start()
        try await waitUntil { monitor.rows != nil }
        monitor.refresh(ifOlderThan: 5)
        try await Task.sleep(for: .milliseconds(50))
        #expect(client.queries.count == 2)
        clock.now = date(5)
        monitor.refresh(ifOlderThan: 5)
        try await waitUntil { client.queries.count > 2 }
        await monitor.stop()
    }
}

private func reply(_ jobs: [SlurmJob]) -> SlurmReply {
    reply(at: 0, jobs)
}
