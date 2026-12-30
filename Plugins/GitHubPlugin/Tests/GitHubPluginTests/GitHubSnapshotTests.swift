import Foundation
import Testing
@testable import GitHubPlugin

struct GitHubSnapshotTests {
    static let fixture = """
        {
          "data": {
            "mine": {
              "nodes": [
                {
                  "number": 12,
                  "title": "Older change",
                  "url": "https://github.com/acme/app/pull/12",
                  "isDraft": false,
                  "reviewDecision": "APPROVED",
                  "updatedAt": "2026-09-30T08:00:00Z",
                  "repository": { "nameWithOwner": "acme/app" },
                  "commits": { "nodes": [{ "commit": { "statusCheckRollup": { "state": "SUCCESS" } } }] }
                },
                {
                  "number": 15,
                  "title": "Work in progress",
                  "url": "https://github.com/acme/app/pull/15",
                  "isDraft": true,
                  "reviewDecision": null,
                  "updatedAt": "2026-10-02T09:30:00Z",
                  "repository": { "nameWithOwner": "acme/app" },
                  "commits": { "nodes": [{ "commit": { "statusCheckRollup": null } }] }
                },
                {
                  "number": 3,
                  "title": "No review decision",
                  "url": "https://github.com/acme/lib/pull/3",
                  "isDraft": false,
                  "updatedAt": "2026-10-01T10:00:00Z",
                  "repository": { "nameWithOwner": "acme/lib" }
                },
                {},
                null
              ]
            },
            "review": {
              "nodes": [
                {
                  "number": 7,
                  "title": "Please review",
                  "url": "https://github.com/other/tool/pull/7",
                  "isDraft": false,
                  "updatedAt": "2026-10-01T12:00:00Z",
                  "author": { "login": "octocat" },
                  "repository": { "nameWithOwner": "other/tool" }
                },
                {
                  "number": 8,
                  "title": "Ghost author",
                  "url": "https://github.com/other/tool/pull/8",
                  "isDraft": true,
                  "updatedAt": "2026-10-02T12:00:00Z",
                  "author": null,
                  "repository": { "nameWithOwner": "other/tool" }
                }
              ]
            }
          }
        }
        """

    @Test func decodesBothSectionsNewestFirst() throws {
        let snapshot = try GitHubSnapshot.decode(Data(Self.fixture.utf8))
        #expect(snapshot.mine.map(\.number) == [15, 3, 12])
        #expect(snapshot.reviewRequested.map(\.number) == [8, 7])
        #expect(snapshot.mine[0].reference == "acme/app #15")
        #expect(snapshot.mine[0].url == URL(string: "https://github.com/acme/app/pull/15"))
        #expect(snapshot.mine[0].updatedAt == Date(timeIntervalSince1970: 1_790_933_400))
        #expect(snapshot.reviewRequested[1].author == "octocat")
        #expect(snapshot.reviewRequested[0].author == nil)
    }

    @Test func decodesDraftsAndMissingReviewDecisions() throws {
        let snapshot = try GitHubSnapshot.decode(Data(Self.fixture.utf8))
        let draft = try #require(snapshot.mine.first { $0.number == 15 })
        let undecided = try #require(snapshot.mine.first { $0.number == 3 })
        let approved = try #require(snapshot.mine.first { $0.number == 12 })
        #expect(draft.isDraft)
        #expect(draft.reviewDecision == nil)
        #expect(draft.reviewChip == .draft)
        #expect(undecided.reviewDecision == nil)
        #expect(undecided.reviewChip == nil)
        #expect(approved.reviewDecision == .approved)
        #expect(approved.reviewChip == .approved)
    }

    @Test func countsTheChecksThatAreDone() throws {
        let running = Self.fixture.replacing(#"{ "state": "SUCCESS" }"#, with: """
            { "state": "PENDING", "contexts": {
              "totalCount": 12,
              "checkRunCountsByState": [{ "state": "SUCCESS", "count": 4 }, { "state": "IN_PROGRESS", "count": 2 }, { "state": "QUEUED", "count": 1 }, { "state": "WAITING", "count": 2 }],
              "statusContextCountsByState": [{ "state": "PENDING", "count": 1 }, { "state": "EXPECTED", "count": 1 }, { "state": "SUCCESS", "count": 1 }]
            } }
            """)
        let snapshot = try GitHubSnapshot.decode(Data(running.utf8))
        let pullRequest = try #require(snapshot.mine.first { $0.number == 12 })
        #expect(pullRequest.checks == .pending)
        #expect(pullRequest.checkProgress == CheckProgress(done: 5, total: 12))
        #expect(snapshot.mine.first { $0.number == 15 }?.checkProgress == nil)
    }

    @Test func missingCountsLeaveOutOnlyTheProgress() throws {
        let running = Self.fixture.replacing(#"{ "state": "SUCCESS" }"#, with: #"{ "state": "PENDING", "contexts": { "totalCount": 9, "checkRunCountsByState": null, "statusContextCountsByState": [] } }"#)
        let pullRequest = try #require(try GitHubSnapshot.decode(Data(running.utf8)).mine.first { $0.number == 12 })
        #expect(pullRequest.checks == .pending)
        #expect(pullRequest.checkProgress == nil)
    }

    @Test func describesTheReviewOrElseTheChecks() {
        #expect(pullRequest(1, reviewDecision: .reviewRequired, checks: .failing).status == "Waiting for review")
        #expect(pullRequest(1, isDraft: true, checks: .passing).status == "Draft")
        #expect(pullRequest(1, checks: .failing).status == "Checks failed")
        #expect(pullRequest(1, checks: .pending).status == "Checks running")
        #expect(pullRequest(1).status == "Open")
        var running = pullRequest(1, checks: .pending)
        running.checkProgress = CheckProgress(done: 2, total: 3)
        #expect(running.status == "2 of 3 checks done")
        #expect(running.age(at: running.updatedAt + 30) == "just now")
        #expect(running.age(at: running.updatedAt + 7200) == "2h ago")
    }

    @Test func mapsReviewDecisionsToChips() {
        func chip(_ decision: ReviewDecision?, draft: Bool = false) -> ReviewChip? {
            PullRequest(number: 1, title: "t", url: URL(string: "https://github.com/a/b/pull/1")!, repository: "a/b", isDraft: draft, reviewDecision: decision, updatedAt: .now).reviewChip
        }
        #expect(chip(.approved) == .approved)
        #expect(chip(.changesRequested) == .changesRequested)
        #expect(chip(.reviewRequired) == .reviewRequired)
        #expect(chip(nil) == nil)
        #expect(chip(.approved, draft: true) == .draft)
    }

    @Test func decodesCheckRollups() throws {
        let snapshot = try GitHubSnapshot.decode(Data(Self.fixture.utf8))
        #expect(snapshot.mine.first { $0.number == 12 }?.checks == .passing)
        #expect(snapshot.mine.first { $0.number == 15 }?.checks == nil)
        #expect(snapshot.mine.first { $0.number == 3 }?.checks == nil)
        #expect(snapshot.reviewRequested.allSatisfy { $0.checks == nil })
    }

    @Test func mapsEveryRollupState() throws {
        func checks(_ rollup: String) throws -> CheckStatus? {
            let json = """
                {"data":{"mine":{"nodes":[{"number":1,"title":"t","url":"https://github.com/a/b/pull/1","isDraft":false,"updatedAt":"2026-10-01T00:00:00Z","repository":{"nameWithOwner":"a/b"},"commits":{"nodes":[\(rollup)]}}]},"review":{"nodes":[]}}}
                """
            return try GitHubSnapshot.decode(Data(json.utf8)).mine.first?.checks
        }
        func state(_ state: String) -> String {
            #"{"commit":{"statusCheckRollup":{"state":"\#(state)"}}}"#
        }
        #expect(try checks(state("SUCCESS")) == .passing)
        #expect(try checks(state("FAILURE")) == .failing)
        #expect(try checks(state("ERROR")) == .failing)
        #expect(try checks(state("PENDING")) == .pending)
        #expect(try checks(state("EXPECTED")) == .pending)
        #expect(try checks(state("SOMETHING_NEW")) == nil)
        #expect(try checks(#"{"commit":{"statusCheckRollup":null}}"#) == nil)
        #expect(try checks("null") == nil)
        #expect(try checks("") == nil)
    }

    @Test func reportsGraphQLErrorsWithoutData() {
        let json = #"{"errors":[{"message":"Something went wrong"}]}"#
        #expect(throws: GitHubError.failed("Something went wrong")) {
            try GitHubSnapshot.decode(Data(json.utf8))
        }
    }

    @Test func rejectsMalformedOutput() {
        #expect(throws: (any Error).self) {
            try GitHubSnapshot.decode(Data("not json".utf8))
        }
    }
}
