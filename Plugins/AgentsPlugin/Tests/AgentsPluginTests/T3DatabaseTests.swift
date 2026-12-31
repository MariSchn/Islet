import Foundation
import SQLite3
import Testing
@testable import AgentsPlugin

@MainActor
struct T3DatabaseTests {
    /// The parts of T3 Code's database that Islet reads, with a thread "t" for the session "s1".
    private final class Fixture {
        let home = FileManager.default.temporaryDirectory.appending(path: "T3DatabaseTests.\(UUID().uuidString)", directoryHint: .isDirectory)
        let database: T3Database
        private var connection: OpaquePointer?

        init(nativeID: String = "s1") throws {
            database = T3Database(home: home)
            try FileManager.default.createDirectory(at: URL(filePath: database.path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try #require(sqlite3_open(database.path, &connection) == SQLITE_OK)
            try run("""
                pragma journal_mode = wal;
                create table orchestration_v2_projection_provider_threads (provider_thread_id, thread_id, payload_json);
                create table orchestration_v2_projection_threads (thread_id, active_provider_thread_id, payload_json);
                create table orchestration_v2_projection_subagents (subagent_id, thread_id, origin, status, completion_delivery_state, payload_json);
                create table orchestration_v2_projection_runs (run_id, thread_id, ordinal, status, payload_json);
                create table orchestration_v2_projection_turn_items (run_id, type);
                create table orchestration_v2_projection_messages (message_id, thread_id, run_id, role, created_at, payload_json);
                insert into orchestration_v2_projection_provider_threads values ('p0', 'new', '{"nativeThreadRef":null}'), ('p2', 'other', '{"nativeThreadRef":{"nativeId":"s2"}}'), ('p1', 't', '{"nativeThreadRef":{"nativeId":"\(nativeID)"}}');
                insert into orchestration_v2_projection_threads values ('new', null, '{}'), ('other', 'p2', '{}'), ('t', 'p1', '{}');
                """)
        }

        deinit {
            sqlite3_close(connection)
            try? FileManager.default.removeItem(at: home)
        }

        func run(_ sql: String) throws {
            try #require(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(connection)))")
        }

        func addTask(_ status: String, delivery: String? = nil, origin: String = "app_owned", thread: String = "t") throws {
            try run("insert into orchestration_v2_projection_subagents values ('a', '\(thread)', '\(origin)', '\(status)', \(delivery.map { "'\($0)'" } ?? "null"), '{\"title\":\"Review\",\"prompt\":\"Review it\"}')")
        }

        func addRun(_ ordinal: Int, _ status: String, isStopped: Bool = false, isHeld: Bool = false) throws {
            try run("insert into orchestration_v2_projection_runs values ('r\(ordinal)', 't', \(ordinal), '\(status)', '{\(isHeld ? "\"queueHeld\":true" : "")}')")
            try run("insert into orchestration_v2_projection_turn_items values ('r\(ordinal)', '\(isStopped ? "run_interrupt_request" : "user_message")')")
        }

        func addMessage(_ text: String, createdBy: String, source: String, at time: Int, run: Int? = nil, taskIDs: [String]? = nil) throws {
            var message: [String: Any] = ["text": text, "createdBy": createdBy, "creationSource": source]
            if let taskIDs { message["delegatedCompletion"] = ["taskIds": taskIDs] }
            let payload = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
            try self.run("insert into orchestration_v2_projection_messages values ('message:a%3A\(time)', 't', \(run.map { "'r\($0)'" } ?? "null"), 'user', '\(time)', '\(payload.replacing("'", with: "''"))')")
        }
    }

    private static let review = BackgroundTask(id: "a", label: "Waiting for agent: Review")

    private func event(_ kind: HookEvent.Kind, _ prompt: String? = nil, terminal: TerminalApp? = .t3Code) -> HookEvent {
        HookEvent(kind: kind, sessionID: "s1", prompt: prompt, terminal: terminal)
    }

    @Test func waitsForDelegatedTasksUntilTheirResultsAreDelivered() throws {
        for (status, delivery, broughtTasks, isAwaited) in [
            ("pending", nil, nil, true),
            ("running", nil, nil, true),
            ("running", "disposed", nil, false),
            ("completed", "pending", nil, true),
            ("failed", "pending", nil, true),
            // T3 Code is about to start a turn with the result.
            ("completed", "claimed", nil, true),
            ("completed", "claimed", ["b"], true),
            ("completed", "claimed", ["b", "a"], false),
            ("completed", "delivered", nil, false),
            // The agent has waited for it within its turn.
            ("completed", nil, nil, false),
            ("interrupted", "disposed", nil, false),
        ] as [(String, String?, [String]?, Bool)] {
            let fixture = try Fixture()
            try fixture.addTask(status, delivery: delivery)
            try fixture.addRun(1, "running")
            if let broughtTasks { try fixture.addMessage("Done", createdBy: "agent", source: "server", at: 1, run: 1, taskIDs: broughtTasks) }
            #expect(fixture.database.continuation(of: "s1") == (isAwaited ? .waiting(for: [Self.review]) : .running), "\(status) \(delivery ?? "")")
        }

        let fixture = try Fixture()
        try fixture.addTask("running", origin: "provider_native")
        try fixture.addTask("running", thread: "other")
        try fixture.addRun(1, "running")
        #expect(fixture.database.continuation(of: "s1") == .running)
    }

    @Test func waitsForPullRequestsThatTheAgentActsOn() throws {
        for (link, isAwaited) in [
            (#""watch":{"checksPending":true,"until":"checks"},"snapshot":{"state":"open"}"#, true),
            (#""watch":{"checksPending":false,"until":"checks"},"snapshot":{"state":"open"}"#, false),
            (#""watch":{"checksPending":false,"until":"merged"},"snapshot":{"state":"open"}"#, true),
            (#""watch":{"checksPending":false},"snapshot":{"state":"merged"}"#, true),
            (#""watch":{"startedAt":"2026-12-31"},"snapshot":null"#, true),
            (#""watch":{"checksPending":true},"source":"stack-dismissed""#, false),
            (#""endedWatch":{"checksPending":true},"snapshot":{"state":"open"}"#, false),
        ] {
            let fixture = try Fixture()
            try fixture.addRun(1, "completed")
            try fixture.run(#"update orchestration_v2_projection_threads set payload_json = '{"pullRequests":[{"number":7,"url":"https://example.com/7",\#(link)}]}' where thread_id = 't'"#)
            let watch = BackgroundTask(id: "pull-request-watch:https://example.com/7", label: "Watching pull request #7")
            #expect(fixture.database.continuation(of: "s1") == (isAwaited ? .waiting(for: [watch]) : .nothing), "\(link)")
        }
    }

    @Test func tellsWhatFollowsATurnWithoutTasks() throws {
        for (runs, expected) in [
            ([("completed", false)], .nothing),
            ([("completed", true)], .stopped),
            ([("completed", true), ("completed", false)], .nothing),
            ([("completed", false), ("starting", false)], .running),
            ([("running", false), ("queued", false)], .waiting(for: [BackgroundTask(id: "queue", label: "Waiting for a queued message")])),
            ([], .gone),
        ] as [([(String, Bool)], T3Database.Continuation)] {
            let fixture = try Fixture()
            for (index, run) in runs.enumerated() { try fixture.addRun(index + 1, run.0, isStopped: run.1) }
            #expect(fixture.database.continuation(of: "s1") == expected, "\(runs)")
        }

        // The user's next message, held back after a stop.
        let fixture = try Fixture()
        try fixture.addRun(1, "completed", isStopped: true)
        try fixture.addRun(2, "queued", isHeld: true)
        #expect(fixture.database.continuation(of: "s1") == .stopped)
        #expect(T3Database(home: URL(filePath: "/nonexistent")).continuation(of: "s1") == nil)
    }

    @Test func tellsT3CodesMessagesFromTheUsersOwn() throws {
        let fixture = try Fixture()
        try fixture.addMessage("Delegated task \"Ship it\" [completed]: it's merged", createdBy: "agent", source: "server", at: 1, taskIDs: ["node:6", "node:7"])
        try fixture.addMessage("Ship it", createdBy: "user", source: "web", at: 2)
        try fixture.addMessage("Summarize the README", createdBy: "agent", source: "mcp", at: 3)
        try fixture.addMessage("Continue", createdBy: "user", source: "web", at: 4)
        try fixture.addMessage("Continue", createdBy: "agent", source: "server", at: 5)
        for (prompt, text, isFromT3) in [
            ("Ship it", "Ship it", false),
            ("Note: Stop on this thread also stopped these tasks.\n\nUser message:\nShip it", "Ship it", false),
            ("Delegated task \"Ship it\" [completed]: it's merged", "Delegated task \"Ship it\" [completed]: it's merged", true),
            ("[T3 Code: another agent sent this message, not the user.]\n\nSummarize the README", "Summarize the README", false),
            (#"Delegated task finished. Read the result with task_status {"taskId":"node:7"}"#, "Delegated task \"Ship it\" [completed]: it's merged", true),
            (#"Read the message with t3_thread_read {"threadId":"t","itemId":"turn-item:message:message%3Aa%253A3"}"#, "Summarize the README", false),
            ("Continue", "Continue", true),
            ("Something else", "Something else", false),
        ] {
            let event = fixture.database.completing(event(.userPromptSubmit, prompt))
            #expect(event.prompt == text)
            #expect(event.isPromptFromT3 == isFromT3 && event.isTaskNotification == isFromT3, "\(prompt)")
        }
        // Claude Code brings the result of its own subagent, which T3 Code has stored as well.
        try fixture.addMessage("All tests pass", createdBy: "agent", source: "provider", at: 6)
        let notification = event(.userPromptSubmit, "<task-notification>\n<task-id>a1</task-id>\n<status>completed</status>\n<result>All tests pass</result>\n</task-notification>")
        #expect(fixture.database.completing(notification) == notification)
        // After a change of the agent, the new one gets the earlier messages first.
        #expect(fixture.database.completing(event(.userPromptSubmit, "Earlier: Delegated task \"Ship it\" [completed]: it's merged\n\nShip it")).prompt == "Ship it")
        let elsewhere = event(.userPromptSubmit, "Note: x\n\nUser message:\nShip it", terminal: TerminalApp(identifier: "ghostty"))
        #expect(fixture.database.completing(elsewhere) == elsewhere)
    }

    @Test func findsPisSessionsByTheirFile() throws {
        let fixture = try Fixture(nativeID: "/home/me/.pi/agent/sessions/x/2026-12-31T10-00-00_s1.jsonl")
        try fixture.addTask("running")
        #expect(fixture.database.completing(event(.stop)).t3Tasks == [Self.review])
        #expect(fixture.database.completing(event(.stop, terminal: nil)).t3Tasks.isEmpty)
    }

    @Test func waitingSessionsFollowWhatBecomesOfTheirTasks() async throws {
        for (isStopped, state, alertCount) in [(true, .interrupted, 0), (false, .done, 1)] as [(Bool, AgentSession.State, Int)] {
            let fixture = try Fixture()
            try fixture.addTask("running")
            try fixture.addRun(1, "completed", isStopped: isStopped)
            let store = AgentSessionStore()
            var alerts = 0
            store.onAlert = { _ in alerts += 1 }
            store.apply(event(.userPromptSubmit, "Ship it"))
            store.apply(fixture.database.completing(event(.stop)))
            await store.updateT3Tasks(from: fixture.database)
            #expect(store.sessions.first?.state == .waiting)

            // T3 Code starts the next turn before the hooks of the agent report it.
            try fixture.run("update orchestration_v2_projection_subagents set status = 'completed', completion_delivery_state = 'disposed'")
            try fixture.addRun(2, "running")
            await store.updateT3Tasks(from: fixture.database)
            #expect(store.sessions.first?.state == .waiting)
            #expect(alerts == 0)

            try fixture.run("delete from orchestration_v2_projection_runs where ordinal = 2")
            await store.updateT3Tasks(from: fixture.database)
            #expect(store.sessions.first?.state == state)
            #expect(alerts == alertCount)
        }
    }

    @Test func waitingSessionsGoWithTheirThread() async throws {
        for (change, isKept) in [
            ("delete from orchestration_v2_projection_subagents; delete from orchestration_v2_projection_runs", false),
            // The user has changed the agent.
            ("update orchestration_v2_projection_threads set active_provider_thread_id = 'p3' where thread_id = 't'", false),
            // An update of T3 Code.
            ("alter table orchestration_v2_projection_subagents rename to tasks", true),
        ] {
            let fixture = try Fixture()
            try fixture.addTask("running")
            try fixture.addRun(1, "completed")
            let store = AgentSessionStore()
            var alerts = 0
            store.onAlert = { _ in alerts += 1 }
            store.apply(event(.userPromptSubmit, "Ship it"))
            store.apply(fixture.database.completing(event(.stop)))

            try fixture.run(change)
            await store.updateT3Tasks(from: fixture.database)
            #expect(store.sessions.map(\.state) == (isKept ? [.waiting] : []), "\(change)")
            #expect(alerts == 0)
        }
    }

    @Test func thePluginAsksTheDatabaseWhileAnAgentWaits() async throws {
        let fixture = try Fixture()
        try fixture.addTask("running")
        try fixture.addRun(1, "running")
        let port = HookServerTests().freePort()
        let controller = AgentsController(token: "t", home: fixture.home, port: port, alerts: .silent)
        await controller.start()
        for body in [#"{"session_id":"s1","hook_event_name":"UserPromptSubmit","prompt":"Ship it"}"#, #"{"session_id":"s1","hook_event_name":"Stop"}"#] {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(HookServer.hookPath)")!)
            request.httpMethod = "POST"
            request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
            request.setValue("com.t3tools.t3code", forHTTPHeaderField: "X-Islet-Terminal")
            request.httpBody = Data(body.utf8)
            _ = try await URLSession.shared.data(for: request)
        }
        #expect(controller.store.sessions.first?.state == .waiting)

        try fixture.run("update orchestration_v2_projection_subagents set status = 'interrupted', completion_delivery_state = 'disposed'; update orchestration_v2_projection_runs set status = 'completed'; insert into orchestration_v2_projection_turn_items values ('r1', 'run_interrupt_request')")
        let deadline = ContinuousClock.now + .seconds(10)
        while controller.store.sessions.first?.state != .interrupted {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(20))
        }
        await controller.stop()
    }
}
