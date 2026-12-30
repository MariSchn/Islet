import Foundation
import Testing
@testable import SlurmPlugin

struct JobDescriptionTests {
    private func describe(_ job: SlurmJob, tasks: Int = 1, at seconds: Int = 0) -> JobDescription {
        JobDescription(row: JobRow(job: job, taskCount: tasks, isNew: false), now: date(seconds))
    }

    private func details(_ description: JobDescription) -> [String] {
        description.details.joined().map { "\($0.title): \($0.value)" }
    }

    private func clock(_ seconds: Int) -> String {
        date(seconds).formatted(date: .omitted, time: .shortened)
    }

    @Test func runningJobsShowWhatIsLeft() {
        let running = describe(job("41", .running, start: 0, end: 12 * 3600), at: 3 * 3600 + 12 * 60)
        #expect(running.status == "3h 12m of 12h")
        #expect(running.time == "8h 48m left")
        #expect(running.isUpcoming)
        let unlimited = describe(job("41", .running, start: 0), at: 90 * 60)
        #expect(unlimited.status == "Running")
        #expect(unlimited.time == "for 1h 30m")
        #expect(details(unlimited).contains("Ends by: No limit"))
        // The clock of the Mac can be behind.
        #expect(describe(job("41", .running, start: 10, end: 3610)).status == "0m of 1h")
    }

    @Test func queuedJobsShowWhyAndWhenTheyStart() {
        let queued = job("41_[0-7]", .queued, submitted: -7800, start: 4560, limit: 7200, reason: "Priority")
        #expect(describe(queued).status == "Waiting for its turn")
        #expect(describe(queued).time == "starts in ~1h 16m")
        #expect(describe(queued, at: 4530).time == "starts in ~1m")
        // The estimate has passed.
        #expect(describe(queued, at: 4560).time == "queued for 3h 26m")
        #expect(describe(job("41", .queued, submitted: -7800)).time == "queued for 2h 10m")
        #expect(!describe(job("41", .queued, submitted: -7800)).isUpcoming)
        #expect(describe(job("41", .queued)).status == "Waiting")
        #expect(describe(job("41", .queued, reason: "QOSMaxJobsPerUserLimit")).status == "Waiting · QOSMaxJobsPerUserLimit")
    }

    @Test func resultsShowWhatHappened() {
        let failed = describe(job("41", .failed("Out of memory"), start: 0, end: 1440), at: 1470)
        #expect(failed.status == "Out of memory after 24m")
        #expect(failed.time == "just now")
        #expect(describe(job("41", .completed, start: 0, end: 7200)).status == "Finished after 2h")
        #expect(describe(job("41", .cancelled, end: 60)).status == "Cancelled")
        #expect(describe(job("41", .ended, start: 0)).status == "Result unknown")
    }

    @Test func theDetailsHaveWhatTheRowLeavesOut() {
        let now = Int(Calendar.current.startOfDay(for: date(0)).timeIntervalSince(date(0))) + 12 * 3600
        let day = 24 * 3600
        var queued = job("41_[0-7]", .queued, submitted: now - day, start: now + day, limit: 5400)
        queued.nodes = "4"
        #expect(details(describe(queued, tasks: 8, at: now)) == ["Queued: Yesterday, \(clock(now))", "Expected start: Tomorrow, \(clock(now))", "Time limit: 1h 30m", "Job ID: 41 · 8 tasks", "Partition: normal", "Nodes: 4"])
        #expect(details(describe(job("41", .queued, submitted: now), at: now)).prefix(3) == ["Queued: \(clock(now))", "Expected start: No estimate yet", "Time limit: None"])
        let running = details(describe(job("41_3", .running, start: now, end: now + 3 * day), at: now))
        #expect(running[0] == "Started: \(clock(now))")
        #expect(running[1].contains(date(now + 3 * day).formatted(.dateTime.weekday(.abbreviated))))
        #expect(running[2] == "Job ID: 41_3")
        #expect(details(describe(job("41", .cancelled, end: now), at: now)).prefix(2) == ["Started: –", "Ended: \(clock(now))"])
    }

    @Test(arguments: [(0, "just now"), (4, "just now"), (8, "8s ago"), (125, "2m ago"), (7300, "2h ago")])
    func theLastUpdateCountsTheSeconds(age: TimeInterval, text: String) {
        let now = Date.now
        #expect(JobDescription.lastUpdate(now - age, now: now) == "Updated \(text)")
    }
}
