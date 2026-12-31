import Foundation
import Testing
@testable import AgentsPlugin

extension T3Thread {
    /// A working thread as T3 Code 0.1.18 sent it.
    private static let recorded = #"{"createdBy":"agent","creationSource":"mcp","id":"t1","projectId":"p1","title":"Fix the build","providerInstanceId":"claudeAgent","modelSelection":{"instanceId":"claudeAgent","model":"claude-sonnet-4-6"},"runtimeMode":"approval-required","interactionMode":"default","branch":"main","worktreePath":null,"pullRequests":[],"lineage":{"parentThreadId":null,"relationshipToParent":null,"rootThreadId":"t1"},"forkedFrom":null,"activeProviderThreadId":"pt1","latestRunId":"r1","latestRunRequestedAt":"2026-12-30T11:41:40.349Z","latestRunStartedAt":"2026-12-30T11:41:40.409Z","latestRunCompletedAt":null,"latestRunStopRequested":false,"latestRunBackgroundWake":false,"latestRunQuiet":false,"activeRunId":"r1","activityRunStartedAt":"2026-12-30T11:41:40.409Z","activityRunStatus":"running","blockedOnThreadWait":false,"handoffBlocked":true,"status":"running","lastError":null,"lastErrorClass":null,"lastErrorCode":null,"usageLimitResetAt":null,"pendingRuntimeRequest":null,"pendingGuestMessageCount":0,"latestVisibleMessage":null,"latestUserMessageAt":"2026-12-30T11:41:40.349Z","latestUserAuthoredMessageAt":null,"hasActionableProposedPlan":false,"pendingBackgroundTasks":[],"providerInstanceHistory":["claudeAgent"],"goal":null,"itemCount":2,"visibleItemCount":2,"createdAt":"2026-12-30T11:41:40.347Z","updatedAt":"2026-12-30T11:41:40.409Z","archivedAt":null,"settledOverride":null,"settledAt":null,"unsettledAt":null,"snoozedUntil":null,"snoozedAt":null,"limitRecovery":null,"pinnedAt":null,"autoSettleDisabledAt":null,"pinOrderKey":null,"lastVisitedAt":"2026-12-30T11:41:40.347Z","opens":null,"titleRegeneration":null,"lastTitleRegeneration":null,"deletedAt":null}"#

    /// What the row of a finished turn has in common.
    static var completed: [String: Any] {
        ["status": "completed", "activeRunId": NSNull(), "activityRunStatus": NSNull(), "activityRunStartedAt": NSNull(), "latestRunCompletedAt": "2026-12-30T11:42:10.409Z"]
    }

    static func json(_ changes: [String: Any] = [:]) throws -> String {
        let thread = try #require(try JSONSerialization.jsonObject(with: Data(recorded.utf8)) as? [String: Any]).merging(changes) { $1 }
        return String(decoding: try JSONSerialization.data(withJSONObject: thread), as: UTF8.self)
    }

    static func make(_ changes: [String: Any] = [:]) throws -> T3Thread {
        let message = try T3Message.decode(.string(#"{"_tag":"Chunk","requestId":"1","values":[{"kind":"thread.updated","sequence":7,"location":"active","thread":\#(json(changes))}]}"#))
        guard case .thread(let thread) = try #require(message.updates.first) else { throw T3Error.unsupportedVersion }
        return thread
    }
}

struct T3ThreadTests {
    private func session(_ changes: [String: Any]...) throws -> AgentSession? {
        try T3Thread.make(changes.reduce([:]) { $0.merging($1) { $1 } }).session(on: "node1", of: "https://t3.example/", in: "/home/me/Islet")
    }

    @Test func aThreadBecomesARowWithWhatT3CodeKnows() throws {
        let session = try #require(try session(["modelSelection": ["instanceId": "claudeAgent", "model": "claude-opus-5-6[1m]", "options": [["id": "fastMode", "value": true], ["id": "effort", "value": "high"]]]]))
        #expect(session.id == "t1")
        #expect(session.agent == .claudeCode)
        #expect(session.title == "Fix the build")
        #expect(session.projectName == "Islet")
        #expect(session.host == "node1")
        #expect(session.isRemote)
        #expect(session.terminal?.isT3Code == true)
        #expect(session.details.badgeText == "Opus 5.6 · high")
        #expect(session.details.branch == "main")
        #expect(session.state == .working)
        #expect(session.t3Run == "r1")
        #expect(abs(session.turnStartedAt.timeIntervalSince1970 - 1_798_630_900.409) < 0.001)
    }

    @Test func turnsFollowTheStatusInT3Code() throws {
        for status in ["preparing", "starting", "running", "waiting"] {
            #expect(try session(["status": status, "activityRunStatus": status])?.state == .working)
        }
        // A message that waits for the running turn to end.
        #expect(try session(["status": "queued"])?.state == .working)
        #expect(try session(["status": "queued", "activityRunStatus": NSNull()])?.state == .starting)
        #expect(try session(T3Thread.completed)?.state == .done)
        #expect(try session(T3Thread.completed, ["latestRunStopRequested": true])?.state == .interrupted)
        #expect(try session(T3Thread.completed, ["status": "cancelled"])?.state == .interrupted)
        #expect(try session(T3Thread.completed, ["status": "failed", "lastError": "Usage limit reached\nDetails"])?.state == .failed("Usage limit reached"))
        #expect(try session(T3Thread.completed, ["status": "failed"])?.state == .failed("The request failed"))

        let finished = try #require(try session(T3Thread.completed, ["updatedAt": "2026-12-30T12:00:00.000Z"]))
        #expect(finished.t3Run == "r1")
        #expect(abs(finished.updatedAt.timeIntervalSince(finished.turnStartedAt) - 30) < 0.001)
    }

    @Test func requestsNeedTheUser() throws {
        #expect(try session(["pendingRuntimeRequest": ["id": "q", "kind": "command"]])?.state == .needsAttention("Needs permission"))
        #expect(try session(["pendingRuntimeRequest": ["id": "q", "kind": "user_input", "blocking": false]])?.state == .needsAttention("Has a question"))
        #expect(try session(["pendingRuntimeRequest": ["id": "q", "kind": "auth_refresh"]])?.state == .working)
        #expect(try session(T3Thread.completed, ["pendingBackgroundTasks": [["taskId": "b", "kind": "command", "needsUserAction": true]]])?.state == .needsAttention("Waiting for your input"))
    }

    @Test func aTurnIsNotOverWhileTheAgentWaitsForBackgroundWork() throws {
        func state(_ task: [String: Any], _ changes: [String: Any] = [:]) throws -> AgentSession.State? {
            try session(T3Thread.completed, ["pendingBackgroundTasks": [task]], changes)?.state
        }
        let agent = try #require(try session(T3Thread.completed, ["pendingBackgroundTasks": [["taskId": "a", "kind": "subagent", "description": "Review"]]]))
        #expect(agent.state == .waiting)
        #expect(BackgroundTask.label(for: agent.awaitedTasks) == "Waiting for agent: Review")
        #expect(try state(["taskId": "b", "kind": "command"]) == .done)
        #expect(try state(["taskId": "b", "kind": "command", "awaited": true]) == .waiting)
        #expect(try state(["taskId": "m", "kind": "monitor"]) == .done)
        #expect(try state(["taskId": "m", "kind": "monitor"], ["latestRunBackgroundWake": true]) == .waiting)
        #expect(try state(["taskId": "pull-request-watch:1", "kind": "monitor"], ["latestRunBackgroundWake": true]) == .done)
        #expect(BackgroundTask(id: "pull-request-watch:1", kind: "monitor", description: "Watching pull request #1").label == "Watching pull request #1")
    }

    @Test func onlyThreadsForTheListBecomeRows() throws {
        #expect(try session(["settledOverride": "settled"]) != nil)
        #expect(try session(T3Thread.completed, ["settledOverride": "settled"]) == nil)
        #expect(try session(T3Thread.completed, ["settledOverride": "settled", "pendingBackgroundTasks": [["taskId": "a", "kind": "subagent"]]]) != nil)
        #expect(try session(T3Thread.completed, ["settledOverride": "settled", "pendingBackgroundTasks": [["taskId": "m", "kind": "monitor"]], "latestRunBackgroundWake": true]) == nil)
        #expect(try session(T3Thread.completed, ["latestRunQuiet": true]) == nil)
        #expect(try session(["delegatedFrom": ["threadId": "t0"]]) != nil)
        #expect(try session(T3Thread.completed, ["delegatedFrom": ["threadId": "t0"]]) == nil)
        #expect(try session(T3Thread.completed, ["delegatedFrom": NSNull()]) != nil)
        #expect(try session(["lineage": ["relationshipToParent": "fork"]]) != nil)
        #expect(try session(["lineage": ["relationshipToParent": "fork", "sideChat": true]]) == nil)
        #expect(try session(["lineage": ["workflowStep": true]]) == nil)
        #expect(try session(["providerInstanceId": "codex_work"])?.agent == .codex)
        #expect(try session(["providerInstanceId": "opencode"]) == nil)
    }

    @Test func subagentsShowUpWhenOnlyTheUserCanHelp() throws {
        let subagent = ["lineage": ["relationshipToParent": "subagent"]]
        #expect(try session(subagent) == nil)
        #expect(try session(subagent, ["pendingRuntimeRequest": ["kind": "command"]])?.state == .needsAttention("Needs permission"))
        #expect(try session(subagent, ["pendingRuntimeRequest": ["kind": "command"], "creationSource": "provider"]) == nil)
        #expect(try session(subagent, ["pendingRuntimeRequest": ["kind": "user_input"]]) == nil)
        #expect(try session(subagent, ["pendingRuntimeRequest": ["kind": "user_input", "userOnly": true]])?.state == .needsAttention("Has a question"))

        let done = T3Thread.completed.merging(subagent) { $1 }
        #expect(try session(done, ["pendingRuntimeRequest": ["kind": "command"]]) == nil)
        #expect(try session(done, ["pendingRuntimeRequest": ["kind": "command"], "runningSubagentCount": 1]) != nil)
        #expect(try session(done, ["pendingRuntimeRequest": ["kind": "command", "userOnly": true]]) != nil)
    }
}
