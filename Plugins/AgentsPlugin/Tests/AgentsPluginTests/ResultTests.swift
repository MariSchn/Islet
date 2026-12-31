import Foundation
import IsletTestSupport
import Testing
@testable import AgentsPlugin

@MainActor
struct ResultTests {
    @Test func theAnswerOfATurnStaysUntilTheNextPrompt() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "Fix the test"))
        store.apply(HookEvent(kind: .stop, sessionID: "s", lastAssistantMessage: "Fixed **it**."))
        #expect(store.sessions[0].answer == "Fixed **it**.")

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "Now the other one"))
        #expect(store.sessions[0].answer == nil)
        var interruption = HookEvent(kind: .stop, sessionID: "s", lastAssistantMessage: "I'll look")
        interruption.isInterruption = true
        store.apply(interruption)
        #expect(store.sessions[0].answer == nil)
    }

    @Test func anEmptyLastMessageIsNoAnswer() throws {
        let stop = try HookEvent.decode(Data(#"{"session_id":"s","hook_event_name":"Stop","last_assistant_message":""}"#.utf8))
        #expect(stop.lastAssistantMessage == nil)
    }

    @Test(arguments: [
        (AgentSession.Agent.cursor, #"""
        {"role":"user","message":{"content":[{"type":"text","text":"Explain it"}]}}
        {"role":"assistant","message":{"content":[{"type":"text","text":"Earlier answer"}]}}
        {"type":"turn_ended","status":"success"}
        {"role":"user","message":{"content":[{"type":"text","text":"Fix it"}]}}
        """#, #"""
        {"role":"assistant","message":{"content":[{"type":"text","text":"Let me look"},{"type":"tool_use","name":"Read","input":{}}]}}
        {"role":"assistant","message":{"content":[{"type":"text","text":"Fixed"}]}}
        {"type":"turn_ended","status":"success"}
        """#),
        (.antigravity, #"""
        {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"<USER_REQUEST>\nExplain it\n</USER_REQUEST>"}
        {"type":"PLANNER_RESPONSE","source":"MODEL","content":"Earlier answer"}
        {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"<USER_REQUEST>\nFix it\n</USER_REQUEST>"}
        """#, #"""
        {"type":"PLANNER_RESPONSE","source":"MODEL","tool_calls":[{"name":"view_file"}]}
        {"type":"GENERIC","source":"MODEL","content":"The file"}
        {"type":"PLANNER_RESPONSE","source":"MODEL","content":"Fixed"}
        """#),
    ])
    func answersThatNoHookReportsComeFromTheTranscript(agent: AgentSession.Agent, prompt: String, reply: String) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ResultTests.\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try prompt.write(to: url, atomically: true, encoding: .utf8)
        #expect(TranscriptReader.lastAnswer(at: url.path, of: agent) == nil)

        try (prompt + "\n" + reply).write(to: url, atomically: true, encoding: .utf8)
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", transcriptPath: url.path, prompt: "Fix it", agent: agent))
        store.apply(HookEvent(kind: .stop, sessionID: "s", transcriptPath: url.path, agent: agent))
        let deadline = ContinuousClock.now + .seconds(5)
        while store.sessions[0].answer == nil {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.sessions[0].answer == "Fixed")

        // An answer that is read late stays out of the next turn.
        for session in ["s", "other"] {
            store.apply(HookEvent(kind: .userPromptSubmit, sessionID: session, transcriptPath: url.path, prompt: "Fix it", agent: agent))
            store.apply(HookEvent(kind: .stop, sessionID: session, agent: agent))
        }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "And now?", agent: agent))
        store.apply(HookEvent(kind: .stop, sessionID: "s", lastAssistantMessage: "All done", agent: agent))
        try await waitUntil { store.sessions.first { $0.id == "other" }?.answer == "Fixed" }
        #expect(store.sessions.first { $0.id == "s" }?.answer == "All done")
    }

    @Test func resultsAreNewUntilTheUserHasOpenedThem() throws {
        let controller = AgentsController(token: "t", home: URL(filePath: "/nonexistent"), port: 0, alerts: .silent)
        let store = controller.store
        for id in ["a", "b", "c"] {
            store.apply(HookEvent(kind: .userPromptSubmit, sessionID: id, prompt: "go"))
        }
        controller.toggleOpened("a")
        controller.toggleOpened("a")
        for id in ["a", "b", "c"] {
            store.apply(HookEvent(kind: .stop, sessionID: id))
        }
        store.isScreenVisible = true
        #expect(store.sessions.allSatisfy { $0.hasNewResult })

        controller.toggleOpened("a")
        #expect(store.sessions.allSatisfy { $0.hasNewResult })
        controller.toggleOpened("a")
        controller.showTerminal(forSession: "b")
        #expect(store.sessions.filter { $0.hasNewResult }.map(\.id) == ["c"])

        let saved = try JSONDecoder().decode([AgentSession].self, from: JSONEncoder().encode(store.sessions))
        #expect(saved == store.sessions)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "go on"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions.filter { $0.hasNewResult }.map(\.id) == ["c", "a"])
    }

    @Test func aDifferentAnswerIsNewAgain() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .stop, sessionID: "s", lastAssistantMessage: "Done"))
        store.markRead("s")
        store.apply(HookEvent(kind: .stop, sessionID: "s", lastAssistantMessage: "Done"))
        #expect(!store.sessions[0].hasNewResult)
        store.apply(HookEvent(kind: .stop, sessionID: "s", lastAssistantMessage: "Done, and the tests pass"))
        #expect(store.sessions[0].hasNewResult)
    }

    @Test func resultsFromBeforeTheUpdateAreReadIfTheyWereSeen() throws {
        var session = AgentSession(id: "s", agent: .claudeCode, turn: .ended, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        for isSeen in [true, false] {
            session.isSeen = isSeen
            var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
            saved["isRead"] = nil
            #expect(try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: saved)).isRead == isSeen)
        }
    }

    @Test func openedResultsAreReadOnceTheNotchHasBeenClosedForAWhile() async {
        let controller = AgentsController(token: "t", home: URL(filePath: "/nonexistent"), port: 0, alerts: .silent)
        let store = controller.store
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "go"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        controller.toggleOpened("a")

        controller.screenVisibilityChanged(to: false, closeDelay: .zero)
        let closing = controller.closeTask
        controller.screenVisibilityChanged(to: true)
        await closing?.value
        #expect(controller.openedSessionID == "a" && store.sessions[0].hasNewResult)

        controller.screenVisibilityChanged(to: false, closeDelay: .zero)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "go on"))
        await controller.closeTask?.value
        #expect(controller.openedSessionID == "a")

        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        controller.screenVisibilityChanged(to: false, closeDelay: .zero)
        await controller.closeTask?.value
        #expect(controller.openedSessionID == nil && !store.sessions[0].hasNewResult)
    }

    @Test func theTimeOfATurnIncludesTheTasksThatItWaitsFor() {
        var now = Date(timeIntervalSince1970: 1_000)
        let store = AgentSessionStore(now: { now })
        let notification = "<task-notification>\n<task-id>b1</task-id>\n<status>completed</status>\n</task-notification>"
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "Fix CI"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "s", toolName: "Bash", toolResponse: ToolResponse(backgroundTaskID: "b1")))
        store.apply(HookEvent(kind: .stop, sessionID: "s"))
        now += 60
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: notification))
        #expect(store.sessions[0].turnStartedAt == Date(timeIntervalSince1970: 1_000))
        store.apply(HookEvent(kind: .stop, sessionID: "s"))

        now += 60
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: notification))
        #expect(store.sessions[0].turnStartedAt == now)
    }
}
