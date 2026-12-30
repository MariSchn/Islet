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

    private func makeMonitor(_ client: any SlurmClient, interval: TimeInterval = 1000, seenUntil: Date? = nil, seenAt: [SlurmJob.ID: Date] = [:], clearedUntil: Date? = nil, announce: @escaping @MainActor ([JobChange]) -> Void = { _ in }) -> ClusterMonitor {
        ClusterMonitor(host: "cluster", client: client, interval: interval, seenUntil: seenUntil, seenAt: seenAt, clearedUntil: clearedUntil, now: { [clock] in clock.now }, announce: announce)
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
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, folder: cluster.folder)) { announced += $0.compactMap { JobChange.announcement(for: [$0])?.text } }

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
        #expect(try await follow(cluster, with: monitor, at: 3600 + 24 * 3600) == [])
        #expect(announced.count == 2)
    }

    @Test func aJobArrayIsAnnouncedOnce() async throws {
        let cluster = try FakeCluster(jobs: (0..<4).map { task in
            "42_\(task)|\(start)|\(start + 100 * (task + 1))|100|3600|\(task == 1 || task == 2 ? "FAILED" : "COMPLETED")|1|normal|JobArrayTaskLimit|sweep"
        }, time: start)
        var announced: [String] = []
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, folder: cluster.folder)) { announced += $0.compactMap { JobChange.announcement(for: [$0])?.text } }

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
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, folder: cluster.folder)) { announced = $0 }
        _ = try await follow(cluster, with: monitor, at: 0)

        #expect(try await follow(cluster, with: monitor, at: 7200) == ["42 ×1 failed(\"Time limit reached\") new", "41 ×1 completed new"])
        #expect(JobChange.announcement(for: announced)?.text == "1 failed, 1 finished")
    }

    @Test func aResultIsUnknownUntilTheHistoryHasIt() async throws {
        let cluster = try FakeCluster(jobs: ["41|\(start)|\(start)|600|3600|FAILED|1|normal|Priority|train"], time: start)
        try cluster.write("Slurm accounting storage is disabled\n", to: "sacct.error")
        var announced: [JobChange] = []
        let monitor = makeMonitor(SSHSlurmClient(runner: cluster, folder: cluster.folder)) { announced += $0 }
        #expect(try await follow(cluster, with: monitor, at: 0) == ["41 ×1 running"])
        #expect(try await follow(cluster, with: monitor, at: 7200) == ["41 ×1 ended new"])
        #expect(announced.map(\.kind) == [.ended])
        #expect(JobChange.announcement(for: announced)?.text == "Ended: train")
        monitor.markSeen()

        try FileManager.default.removeItem(at: cluster.folder.appending(path: "sacct.error"))
        #expect(try await follow(cluster, with: monitor, at: 7215) == ["41 ×1 ended"])
        #expect(try await follow(cluster, with: monitor, at: 7500) == ["41 ×1 failed(\"Failed\") new"])
        #expect(announced.map(\.kind) == [.ended, .failed])
        let restored = makeMonitor(SSHSlurmClient(runner: cluster, folder: cluster.folder), seenUntil: monitor.seenUntil, seenAt: monitor.seenAt)
        #expect(try await follow(cluster, with: restored, at: 7515) == ["41 ×1 failed(\"Failed\") new"])
    }

    @Test func aLookDoesNotCoverResultsThatAreStillMissing() async {
        let client = StubSlurmClient()
        var announced: [JobChange] = []
        let monitor = makeMonitor(client) { announced += $0 }
        await monitor.check()

        // A job started and failed while the Mac was asleep.
        clock.now = date(3600)
        client.setQueue(.success(reply(at: 3600)))
        client.setHistory(.failure(.timedOut))
        await monitor.check()
        monitor.markSeen()
        #expect(monitor.seenUntil == date(0))

        clock.now = date(3660)
        client.setHistory(.success(reply([job("41", .failed("Failed"), end: 1800)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [true])
        #expect(announced.map(\.kind) == [.failed])
        monitor.markSeen()
        #expect(monitor.seenUntil == date(3600))
    }

    @Test func aSeenResultStaysForADayAfterTheLook() async throws {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running)])))
        let monitor = makeMonitor(client)
        await monitor.check()
        func check(at seconds: Int, _ jobs: [SlurmJob] = []) async {
            clock.now = date(seconds)
            client.setQueue(.success(reply(at: seconds, jobs)))
            await monitor.check()
        }
        let day = 24 * 3600
        await check(at: 60, [job("41", .failed("Failed"), end: 50)])
        // Nobody looks for three days.
        await check(at: 3 * day)
        #expect(monitor.rows?.map(\.isNew) == [true])
        monitor.markSeen()
        await check(at: 4 * day - 1)
        #expect(monitor.rows?.map(\.isEarlier) == [true])
        await check(at: 4 * day)
        #expect(monitor.rows == [])
    }

    @Test func aSeenResultDoesNotComeBackWhileAnotherOneIsMissing() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running), job("42", .queued, name: "evaluate")])))
        var announced: [JobChange] = []
        let monitor = makeMonitor(client) { announced += $0 }
        await monitor.check()
        func check(_ monitor: ClusterMonitor, at seconds: Int) async -> [String]? {
            clock.now = date(seconds)
            client.setQueue(.success(reply(at: seconds)))
            await monitor.check()
            return monitor.rows?.map { $0.job.id + ($0.isNew ? " new" : "") }
        }
        // The history never lists the job that waited for the failed one.
        client.setHistory(.success(reply([job("41", .failed("Failed"), end: 1800)])))
        #expect(await check(monitor, at: 3600) == ["41 new", "42 new"])
        monitor.markSeen()
        #expect(monitor.seenUntil == date(0))
        #expect(Set(announced.map(\.kind)) == [.failed, .ended])

        let restored = makeMonitor(client, seenUntil: monitor.seenUntil, seenAt: monitor.seenAt)
        #expect(await check(restored, at: 7200) == ["41"])

        let day = 24 * 3600
        #expect(await check(monitor, at: day) == ["42", "41"])
        // The second of these checks doesn't ask for the history.
        for seconds in [day + 3600, day + 3615, day + 7200] {
            #expect(await check(monitor, at: seconds) == [])
        }
        #expect(announced.count == 2)
    }

    @Test func withoutAHistoryLooksAreForgottenAfterTwoWeeks() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running)])), history: .failure(.commandFailed("Slurm accounting storage is disabled")))
        let monitor = makeMonitor(client)
        await monitor.check()
        client.setQueue(.success(reply(at: 60, [job("41", .completed, end: 50)])))
        await monitor.check()
        monitor.markSeen()
        let twoWeeks = 14 * 24 * 3600
        client.setQueue(.success(reply(at: twoWeeks)))
        await monitor.check()
        #expect(monitor.seenAt == ["41": date(60)])
        client.setQueue(.success(reply(at: twoWeeks + 60)))
        await monitor.check()
        #expect(monitor.seenAt.isEmpty)
    }

    @Test func aRetryReplacesTheSeenResult() async throws {
        let client = StubSlurmClient()
        let monitor = makeMonitor(client)
        await monitor.check()
        func check(at seconds: Int, _ jobs: [SlurmJob]) async -> [String]? {
            clock.now = date(seconds)
            client.setQueue(.success(reply(at: seconds, jobs)))
            await monitor.check()
            return monitor.rows?.map(\.job.id)
        }
        let failed = [job("41", .failed("Failed"), submitted: 10, end: 60), job("42", .failed("Failed"), submitted: 10, end: 60, name: "other")]
        // Submitted before the job failed, so it is no retry.
        let sibling = job("43", .running, submitted: 11)
        let retry = job("44", .queued, submitted: 90)
        #expect(await check(at: 75, failed + [sibling]) == ["41", "42", "43"])
        #expect(await check(at: 100, failed + [sibling, retry]) == ["41", "42", "43", "44"])
        monitor.markSeen()
        #expect(monitor.rows?.map(\.job.id) == ["43", "44", "42"])
        #expect(await check(at: 115, failed + [sibling, job("44", .cancelled, submitted: 90, end: 110)]) == ["43", "44", "42"])
    }

    @Test func aRequeuedTaskIsNoRetryOfItsArray() async {
        let client = StubSlurmClient(queue: .success(reply([job("42_0", .running, submitted: -60), job("42_1", .running, submitted: -60)])))
        let monitor = makeMonitor(client)
        await monitor.check()
        let failed = job("42_0", .failed("Failed"), submitted: -60, end: 50)
        client.setQueue(.success(reply(at: 60, [failed, job("42_1", .running, submitted: -60)])))
        await monitor.check()
        monitor.markSeen()
        client.setQueue(.success(reply(at: 120, [failed, job("42_1", .queued, submitted: 100)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.job.id) == ["42_1", "42_0"])
    }

    @Test func clearingRemovesTheSeenResults() async throws {
        let client = StubSlurmClient(queue: .success(reply([job("41", .running), job("42", .running, name: "other")])))
        let monitor = makeMonitor(client)
        await monitor.check()
        let results = [job("41", .completed, end: 50), job("42", .failed("Failed"), end: 40, name: "other")]
        client.setQueue(.success(reply(at: 60, [results[0], job("42", .running, name: "other")])))
        await monitor.check()
        monitor.markSeen()
        // Its end arrives late, and before the user clears the list.
        client.setQueue(.success(reply(at: 75, results)))
        await monitor.check()
        monitor.clearEarlier()
        #expect(monitor.rows?.map(\.job.id) == ["42"])
        monitor.markSeen()
        await monitor.check()
        #expect(monitor.rows?.map(\.job.id) == ["42"])

        let restored = makeMonitor(StubSlurmClient(queue: .success(reply(at: 90, results))), seenUntil: monitor.seenUntil, clearedUntil: monitor.clearedUntil)
        await restored.check()
        #expect(restored.rows?.contains { $0.job.id == "41" } == false)
    }

    @Test func earlierResultsAreListedWhenThereIsNothingElse() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .completed, end: -10), job("42", .running, name: "other")])))
        let monitor = makeMonitor(client)
        await monitor.check()
        #expect(!monitor.showsEarlier)
        monitor.toggleEarlier()
        #expect(monitor.showsEarlier)
        monitor.markSeen()
        #expect(!monitor.showsEarlier)
        client.setQueue(.success(reply(at: 60, [job("41", .completed, end: -10)])))
        client.setHistory(.success(reply([job("42", .completed, end: 50, name: "other")])))
        await monitor.check()
        #expect(!monitor.showsEarlier)
        monitor.markSeen()
        #expect(monitor.showsEarlier)
        monitor.toggleEarlier()
        #expect(!monitor.showsEarlier)
    }

    @Test func aCardStaysOpenUntilItsRowIsGone() async throws {
        let client = StubSlurmClient(queue: .success(reply([job("42_0", .completed, end: -10), job("42_1", .running)])))
        let monitor = makeMonitor(client)
        await monitor.check()
        let row = try #require(monitor.rows?.first { $0.job.id == "42_1" }?.id)
        monitor.toggleExpanded(row)
        await monitor.check()
        #expect(monitor.expandedRows == [row])
        monitor.toggleExpanded(row)
        #expect(monitor.expandedRows.isEmpty)
        monitor.toggleExpanded(row)
        client.setQueue(.success(reply(at: 60, [job("42_1", .completed, end: 50)])))
        await monitor.check()
        #expect(monitor.expandedRows.isEmpty)
    }

    @Test func aQueuedJobThatVanishesHasNoStart() async {
        let client = StubSlurmClient(queue: .success(reply([job("41", .queued, start: 600)])))
        let monitor = makeMonitor(client)
        await monitor.check()
        client.setQueue(.success(reply(at: 60)))
        await monitor.check()
        #expect(monitor.rows?.map(\.job) == [job("41", .ended, end: 60)])
    }

    @Test func afterALaunchOnlyResultsSinceTheLastLookAreNew() async throws {
        let jobs = [job("41", .completed, start: -900, end: -600), job("42", .failed("Failed"), start: -900, end: -100), job("43", .running)]
        let client = StubSlurmClient(queue: .success(reply(Array(jobs.suffix(1)))), history: .success(reply(jobs)))
        var announced: [JobChange] = []
        let monitor = makeMonitor(client, seenUntil: date(-300)) { announced += $0 }
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [true, false, false])
        #expect(monitor.rows?.map(\.job.id) == ["42", "43", "41"])
        #expect(monitor.seenUntil == date(-300))
        #expect(announced.isEmpty)

        // Everything that happened before a cluster was added is old.
        let added = makeMonitor(client)
        await added.check()
        #expect(added.rows?.map(\.isNew) == [false, false, false])
        #expect(added.seenUntil == date(0))
    }

    @Test func asksForTheHistoryOnlyWhenTheQueueIsNotEnough() async {
        let client = StubSlurmClient()
        let monitor = makeMonitor(client, seenUntil: date(-3 * 24 * 3600))
        func queries(at seconds: Int, _ jobs: [SlurmJob]) async -> [SlurmQuery] {
            let count = client.queries.count
            clock.now = date(seconds)
            client.setQueue(.success(reply(at: seconds, jobs)))
            await monitor.check()
            return Array(client.queries.dropFirst(count))
        }
        let tasks = [job("42_0", .running), job("42_1", .running)]
        #expect(await queries(at: 0, [job("41", .running), job("42_[0-3]", .queued)]) == [.queue, .history(seconds: 3 * 24 * 3600)])
        #expect(await queries(at: 15, [job("41", .running)] + tasks) == [.queue])
        // A job has left the queue. Its result is recorded a little later.
        client.setHistory(.success(reply([job("41", .running)])))
        #expect(await queries(at: 30, tasks) == [.queue, .history(seconds: 330)])
        #expect(monitor.rows?.map(\.job.state) == [.ended, .running])
        #expect(await queries(at: 45, tasks) == [.queue])
        client.setHistory(.success(reply([job("41", .completed, end: 20)])))
        #expect(await queries(at: 90, tasks) == [.queue, .history(seconds: 390)])
        #expect(monitor.rows?.map(\.job.state) == [.completed, .running])
        // The queue still lists what ended within three minutes, but not within five.
        #expect(await queries(at: 270, tasks) == [.queue])
        #expect(await queries(at: 570, tasks) == [.queue, .history(seconds: 780)])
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

        // It is queued again and fails between two checks.
        monitor.markSeen()
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [false])
        client.setQueue(.success(reply(at: 40, [job("41", .failed("Node failed"), end: 35)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [true])

        // It is queued again and cancelled after the user has cleared the list.
        monitor.markSeen()
        monitor.clearEarlier()
        #expect(monitor.rows == [])
        client.setQueue(.success(reply(at: 50, [job("41", .cancelled, end: 45)])))
        await monitor.check()
        #expect(monitor.rows?.map(\.isNew) == [false])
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
        clock.now = date(100)
        var pauses: [TimeInterval] = []
        for _ in 0..<6 {
            await monitor.check()
            pauses.append(monitor.pause)
        }
        #expect(pauses == [60, 120, 240, 480, 900, 900])
        #expect(monitor.error == SlurmError.timedOut.localizedDescription)
        #expect(monitor.rows?.map(\.job.id) == ["41"])
        #expect(monitor.updatedAt == date(0))
        monitor.interval = 3600
        #expect(monitor.pause == 3600)

        client.setQueue(.success(reply(at: 10)))
        monitor.interval = 15
        await monitor.check()
        #expect(monitor.error == nil)
        #expect(monitor.updatedAt == date(100))
        #expect(monitor.pause == 15)
    }

    @Test func aHistoryThatDoesNotAnswerDoesNotHideTheQueue() async {
        let client = StubSlurmClient(history: .failure(.timedOut))
        let monitor = makeMonitor(client, interval: 15)
        for seconds in stride(from: 0, through: 900, by: 15) {
            clock.now = date(seconds)
            client.setQueue(.success(reply(at: seconds, [job("41", .running)])))
            await monitor.check()
        }
        #expect(monitor.error == nil)
        #expect(monitor.rows?.map(\.job.state) == [.running])
        // Again after 1, 2, 4 and 8 minutes.
        #expect(client.queries.filter { $0 != .queue }.count == 5)
    }

    @Test func aJobThatStartsBetweenTwoChecksIsAnnounced() async {
        let client = StubSlurmClient()
        var announced: [JobChange] = []
        let monitor = makeMonitor(client) { announced += $0 }
        await monitor.check()
        client.setQueue(.success(reply(at: 15, [job("41", .running), job("42_0", .running), job("42_1", .running), job("43", .queued)])))
        await monitor.check()
        #expect(JobChange.announcement(for: announced)?.text == "2 started")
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

    @Test func waitsLongerAfterAFailure() async throws {
        let client = StubSlurmClient(queue: .failure(.loginFailed))
        let monitor = makeMonitor(client, interval: 0.005)
        monitor.start()
        try await waitUntil { monitor.failures == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(client.queries.count == 1)
        await monitor.stop()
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
