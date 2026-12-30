import Foundation
import Testing
@testable import SlurmPlugin

struct JobRowTests {
    @Test func whatNeedsALookComesFirst() {
        let jobs = [
            job("1", .queued),
            job("2", .queued, start: 500),
            job("3", .queued, start: 400),
            job("4", .running, start: 20),
            job("5", .running, start: 10),
            job("6", .completed, end: 100),
            job("7", .failed("Failed"), end: 90),
            job("8", .completed, end: 80),
            job("9", .cancelled, end: 95),
            job("10", .failed("Failed"), end: 70),
        ]
        #expect(JobRow.rows(for: jobs, new: ["8", "10"]).map(\.job.id) == ["10", "8", "5", "4", "3", "2", "1", "6", "9", "7"])
    }

    @Test func tasksInTheSameStateShareARow() {
        let jobs = [job("1_0", .running), job("1_1", .running), job("1_[2-9]", .queued), job("1_10", .queued), job("2_0", .running), job("3", .running)]
        let rows = JobRow.rows(for: jobs, new: [])
        #expect(rows.map(\.taskCount) == [2, 1, 1, 9])
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test func countsEveryTask() {
        let jobs = [job("1_[0-7]", .queued), job("2", .running), job("3", .completed), job("4", .completed), job("5", .failed("Failed")), job("6", .cancelled), job("7", .ended)]
        let rows = JobRow.rows(for: jobs, new: ["3", "5", "7"])
        #expect(JobCounts(rows.filter { !$0.isEarlier }).text == "1 failed · 1 running · 8 queued · 1 finished · 1 ended")
        #expect(JobCounts(rows.filter(\.isEarlier)).text == "1 finished · 1 cancelled")
        #expect(JobCounts([]).text == "")
    }

    @Test func thePillOnlyNeedsAttentionAfterANewFailure() throws {
        let jobs = [job("1", .running), job("2", .failed("Failed"))]
        let attention = try #require(SlurmPill.status(for: JobRow.rows(for: jobs, new: ["2"])))
        #expect(attention.priority == .attention)
        #expect(attention.ring?.segments.map(\.tint) == [SlurmPill.failedTint, SlurmPill.runningTint])
        #expect(try #require(SlurmPill.status(for: JobRow.rows(for: jobs, new: []))).priority == .ambient)
        #expect(SlurmPill.status(for: JobRow.rows(for: [job("2", .failed("Failed"))], new: [])) == nil)
    }
}
