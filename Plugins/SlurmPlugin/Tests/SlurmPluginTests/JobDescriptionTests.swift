import Foundation
import Testing
@testable import SlurmPlugin

struct JobDescriptionTests {
    private func describe(_ job: SlurmJob, tasks: Int = 1, at seconds: Int = 0) -> JobDescription {
        JobDescription(row: JobRow(job: job, taskCount: tasks, isNew: false), now: date(seconds))
    }

    @Test func runningJobsShowTheirTimeAndLimit() {
        let running = describe(job("41", .running, start: 0, end: 12 * 3600), at: 3 * 3600 + 12 * 60)
        #expect(running.details == "41 · normal · 1 node")
        #expect(running.time == "3h 12m of 12h")
        #expect(describe(job("41", .running, start: 0), at: 90 * 60).time == "1h 30m")
        // The clock of the Mac can be behind.
        #expect(describe(job("41", .running, start: 10, end: 3610)).time == "0m of 1h")
    }

    @Test func queuedJobsShowWhyAndWhenTheyStart() {
        var queued = job("41_[0-7]", .queued, start: 60, reason: "Priority")
        queued.nodes = "4"
        #expect(describe(queued, tasks: 8).details == "41 · 8 tasks · normal · 4 nodes · Priority")
        #expect(describe(queued).time == "expected \(date(60).formatted(date: .omitted, time: .shortened))")
        #expect(describe(queued, at: 120).time == "")
        #expect(describe(job("41", .queued)).time == "")
        #expect(describe(job("41", .queued, start: 3 * 24 * 3600)).time.contains(date(3 * 24 * 3600).formatted(.dateTime.weekday(.abbreviated))))
    }

    @Test func resultsShowWhatHappened() {
        let failed = describe(job("41", .failed("Out of memory"), start: 0, end: 1440), at: 1470)
        #expect(failed.details == "41 · normal · 1 node · Out of memory after 24m")
        #expect(failed.time == "just now")
        #expect(describe(job("41", .completed, start: 0, end: 7200)).details == "41 · normal · 1 node · Finished after 2h")
        #expect(describe(job("41", .cancelled, end: 60)).details == "41 · normal · 1 node · Cancelled")
        #expect(describe(job("41", .ended, start: 0)).details == "41 · normal · 1 node · Result unknown")
    }

    @Test(arguments: [(0, "just now"), (4, "just now"), (8, "8s ago"), (125, "2m ago"), (7300, "2h ago")])
    func theLastUpdateCountsTheSeconds(age: TimeInterval, text: String) {
        let now = Date.now
        #expect(JobDescription.lastUpdate(now - age, now: now) == "Updated \(text)")
    }
}
