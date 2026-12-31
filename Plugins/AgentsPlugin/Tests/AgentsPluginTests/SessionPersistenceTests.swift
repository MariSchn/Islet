import Foundation
import Testing
@testable import AgentsPlugin

@MainActor
struct SessionPersistenceTests {
    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "SessionPersistenceTests." + UUID().uuidString, directoryHint: .isDirectory)
    }

    private func populatedStore() -> AgentSessionStore {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "local", cwd: "/tmp/proj", prompt: "Fix the bug", terminal: TerminalApp(identifier: "iTerm.app"), pid: 100, title: "Bug fix"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "local", toolName: "Read", toolInput: .object(["file_path": .string("/a/b.swift")]), pid: 100))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "local", toolName: "ExitPlanMode", toolInput: .object(["plan": .string("# Plan")]), pid: 100))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "remote", cwd: "/srv", prompt: "Remote task", host: "other", pid: 5))
        return store
    }

    @Test func roundTripsSessionsWithActivitiesPlanAndTitle() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = populatedStore()
        let persistence = SessionPersistence(directory: directory)
        persistence.save(store.snapshot())

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(try #require(persistence.load()), isRunning: { _ in true })
        let session = try #require(restored.sessions.first { $0.id == "local" })
        #expect(session.title == "Bug fix")
        #expect(session.task == "Fix the bug")
        #expect(session.plan == "# Plan")
        #expect(session.activities.map(\.title) == ["Read b.swift"])
        #expect(session.terminal == TerminalApp(identifier: "iTerm.app"))
        #expect(restored.sessions.count == 2)
    }

    @Test func restoredWaitingSessionsCheckTheirTranscriptForFinishedTasks() async throws {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "local", transcriptPath: "/t/a.jsonl", prompt: "go", pid: 100))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "local", toolName: "Bash", toolResponse: ToolResponse(backgroundTaskID: "b1")))
        store.apply(HookEvent(kind: .stop, sessionID: "local"))
        let data = try JSONEncoder().encode(store.snapshot())

        let restored = AgentSessionStore(localHost: { "mac" }, lastPrompt: { _ in nil }, finishedTasks: { path, tasks in path == "/t/a.jsonl" ? tasks.map(\.id) : [] })
        restored.restore(try JSONDecoder().decode(SessionSnapshot.self, from: data), isRunning: { _ in true })
        #expect(restored.sessions[0].state == .waiting)
        #expect(restored.sessions[0].backgroundTasks.map(\.id) == ["b1"])
        let deadline = ContinuousClock.now + .seconds(2)
        while restored.sessions[0].state != .done {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }

    @Test func restoredSessionsStillWaitForTasksInT3Code() throws {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "local", prompt: "go", pid: 100))
        var stop = HookEvent(kind: .stop, sessionID: "local")
        stop.t3Tasks = [BackgroundTask(id: "r", label: "Waiting for agent: Review")]
        store.apply(stop)

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(store.snapshot())), isRunning: { _ in true })
        #expect(restored.sessions.map(\.state) == [.waiting])
        #expect(restored.sessions.map(\.t3Tasks) == [stop.t3Tasks])
    }

    @Test func restoredDelegatedSessionsStayHidden() throws {
        let store = AgentSessionStore(localHost: { "mac" })
        var prompt = HookEvent(kind: .userPromptSubmit, sessionID: "local", prompt: "go", agent: .codex, pid: 100)
        prompt.isDelegated = true
        store.apply(prompt)
        let data = try JSONEncoder().encode(store.snapshot())

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(try JSONDecoder().decode(SessionSnapshot.self, from: data), isRunning: { _ in true })
        // Codex's tool events don't tell.
        restored.apply(HookEvent(kind: .preToolUse, sessionID: "local", toolName: "Bash", agent: .codex))
        #expect(restored.sessions.isEmpty)
    }

    @Test func restoreDropsExitedLocalSessionsAndKeepsRemoteOnes() {
        let store = populatedStore()
        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(store.snapshot(), isRunning: { _ in false })
        #expect(restored.sessions.map(\.id) == ["remote"])
    }

    @Test func restoreDropsRemoteSessionsWithoutRecentUpdates() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock }, localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "old", prompt: "hi", host: "devbox"))
        clock = clock.addingTimeInterval(AgentSessionStore.remoteExpiry)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "new", prompt: "hi", host: "devbox"))
        let restored = AgentSessionStore(now: { clock }, localHost: { "mac" })
        restored.restore(store.snapshot(), isRunning: { _ in false })
        #expect(restored.sessions.map(\.id) == ["new"])
    }

    @Test func restoreDropsLocalSessionsFromBeforeTheLastBoot() {
        let clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock }, localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "old", prompt: "hi", pid: 42))
        let restored = AgentSessionStore(now: { clock }, localHost: { "mac" })
        restored.restore(store.snapshot(), bootTime: clock.addingTimeInterval(60), isRunning: { _ in true })
        #expect(restored.sessions.isEmpty)
        #expect(ProcessMonitor.bootTime < Date())
        #expect(ProcessMonitor.bootTime > .distantPast)
    }

    @Test func restoreDropsSessionsWithoutPid() {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "nopid", prompt: "hi"))
        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(store.snapshot(), isRunning: { _ in true })
        #expect(restored.sessions.isEmpty)
    }

    @Test func restoreClearsPendingRequestsAndStopsUnfinishedTurns() async throws {
        let store = AgentSessionStore(localHost: { "mac" })
        let handled = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "s", toolName: "Bash", toolInput: .object(["command": .string("ls")]), pid: 1)) }
        for _ in 0..<200 where store.sessions.first?.pendingRequests.isEmpty != false {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.sessions[0].pendingRequests.count == 1)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "w", prompt: "go", pid: 2))
        let snapshot = store.snapshot()
        handled.cancel()

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(snapshot, isRunning: { _ in true })
        let attention = try #require(restored.sessions.first { $0.id == "s" })
        #expect(attention.pendingRequests.isEmpty)
        #expect(attention.state == .needsAttention("Waiting for your answer"))
        #expect(restored.sessions.first { $0.id == "w" }?.state == .interrupted)
        restored.apply(HookEvent(kind: .preToolUse, sessionID: "w", toolName: "Read", pid: 2))
        #expect(restored.sessions.first { $0.id == "w" }?.state == .working)
    }

    @Test(arguments: [
        (AgentSession.Agent.claudeCode, [Self.prompt], AgentSession.State.working),
        (.claudeCode, [Self.prompt, Self.toolUse], .working),
        (.claudeCode, [Self.prompt, Self.toolUse, Self.toolResult, #"{"type":"ai-title"}"#], .working),
        (.claudeCode, [Self.prompt, Self.reply], .interrupted),
        (.claudeCode, [Self.prompt, Self.reply, Self.prompt], .working),
        (.claudeCode, [Self.prompt, Self.toolUse, Self.interruption], .interrupted),
        (.claudeCode, [], .interrupted),
        (.codex, [Self.codex("task_started")], .working),
        (.codex, [Self.codex("task_started"), Self.codex("task_complete")], .interrupted),
        (.codex, [Self.codex("task_started"), Self.codex("turn_aborted")], .interrupted),
        (.codex, [Self.codex("task_started"), Self.codex("task_complete"), Self.codex("task_started")], .working),
    ])
    func restoredTurnsGoOnWhenTheTranscriptIsUnfinished(agent: AgentSession.Agent, lines: [String], state: AgentSession.State) throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appending(path: "s.jsonl")
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: transcript)
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", transcriptPath: transcript.path, prompt: "go", agent: agent, pid: 1))

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(store.snapshot(), isRunning: { _ in true })
        #expect(restored.sessions.first?.state == state)
    }

    private nonisolated static let prompt = #"{"type":"user","message":{"role":"user","content":"go"}}"#
    private nonisolated static let toolUse = #"{"type":"assistant","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":"call_1","name":"Bash","input":{}}]}}"#
    private nonisolated static let toolResult = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"call_1","content":"ok"}]}}"#
    private nonisolated static let reply = #"{"type":"assistant","message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"Done"}]}}"#
    private nonisolated static let interruption = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#

    private nonisolated static func codex(_ type: String) -> String {
        #"{"type":"event_msg","payload":{"type":"\#(type)"}}"#
    }

    @Test func restoredPromptsCloseWhenTheTranscriptHasTheAnswer() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appending(path: "s.jsonl")
        try Data((TranscriptMonitorTests.started + "\n").utf8).write(to: transcript)
        let store = AgentSessionStore(localHost: { "mac" })
        for (session, call) in [("answered", "call_1"), ("open", "call_2")] {
            store.apply(HookEvent(kind: .preToolUse, sessionID: session, transcriptPath: transcript.path, toolName: "Bash", toolUseID: call, pid: 1))
            store.apply(HookEvent(kind: .permissionRequest, sessionID: session, toolName: "Bash"))
        }

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(store.snapshot(), isRunning: { _ in true })
        let deadline = ContinuousClock.now + .seconds(2)
        while restored.sessions.first(where: { $0.id == "answered" })?.state != .interrupted {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        #expect(restored.sessions.first { $0.id == "open" }?.state == .needsAttention("Waiting for your answer"))
    }

    @Test func corruptFileIsRenamedAndLoadsNothing() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let persistence = SessionPersistence(directory: directory)
        try Data("not json".utf8).write(to: persistence.fileURL)
        #expect(persistence.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: persistence.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: persistence.fileURL.appendingPathExtension("corrupt").path))
    }

    @Test func changesAreWrittenWithinTheDebounceWindow() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = AgentsController(token: "t", home: directory, port: 0, alerts: .silent, storageDirectory: directory, saveDelay: .milliseconds(50))
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "go", pid: 1))
        controller.sessionsDidChange()
        let file = SessionPersistence(directory: directory).fileURL
        for _ in 0..<300 where !FileManager.default.fileExists(atPath: file.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let snapshot = try #require(SessionPersistence(directory: directory).load())
        #expect(snapshot.sessions.map(\.id) == ["s"])
    }

    @Test func loadsSessionsSavedByOlderVersions() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = populatedStore()
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(store.snapshot())) as? [String: Any])
        json["dismissed"] = nil
        json["sessions"] = try #require(json["sessions"] as? [[String: Any]]).map { session in
            var session = session
            session["hasStatusLineModel"] = nil
            session["requestsInTerminal"] = nil
            session["turn"] = nil
            session["backgroundTasks"] = [["id": "b1", "label": "Waiting: build"]]
            session["state"] = session["id"] as? String == "local" ? ["needsAttention": ["_0": "Wants to ExitPlanMode"]] : ["working": [:]]
            session["activities"] = (session["activities"] as? [[String: Any]] ?? []).map { activity in
                var activity = activity
                activity["call"] = nil
                activity["toolName"] = "Read"
                activity["inputDigest"] = "0a1b"
                return activity
            }
            return session
        }
        let persistence = SessionPersistence(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: json).write(to: persistence.fileURL)

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(try #require(persistence.load()), isRunning: { _ in true })
        #expect(restored.sessions.map { $0.backgroundTasks.map(\.id) } == [["b1"], ["b1"]])
        restored.apply(HookEvent(kind: .postToolUse, sessionID: "local", toolName: "Read", toolInput: .object(["file_path": .string("/a/b.swift")]), pid: 100))
        #expect(restored.sessions.first { $0.id == "local" }?.activities.map(\.isComplete) == [true])
    }

    @Test func dismissedSessionsStayDismissedWhileTheirProcessRuns() {
        let store = populatedStore()
        store.dismiss("local")

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(store.snapshot(), isRunning: { _ in true })
        restored.apply(HookEvent(kind: .preToolUse, sessionID: "local", toolName: "Read", pid: 100))
        #expect(!restored.sessions.contains { $0.id == "local" })

        let exited = AgentSessionStore(localHost: { "mac" })
        exited.restore(store.snapshot(), isRunning: { $0 != 100 })
        #expect(exited.snapshot().dismissed?.isEmpty == true)
    }

    @Test func seenFinishedSessionsStaySeenAfterARestore() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "seen", cwd: "/p/seen", prompt: "go", pid: 1))
        store.apply(HookEvent(kind: .stop, sessionID: "seen", pid: 1))
        store.isScreenVisible = true
        store.isScreenVisible = false
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "new", cwd: "/p/new", prompt: "go", pid: 2))
        store.apply(HookEvent(kind: .stop, sessionID: "new", pid: 2))
        let persistence = SessionPersistence(directory: directory)
        persistence.save(store.snapshot())

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(try #require(persistence.load()), isRunning: { _ in true })
        #expect(restored.pillStatus(for: DisplaySettings())?.text == "new finished")
    }

    @Test func statusLineModelSurvivesARestore() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "go", agent: .antigravity, pid: 1))
        store.applyStatusLine(StatusLineUpdate(sessionID: "s", details: SessionDetails(model: "Gemini 3 Pro")))
        let persistence = SessionPersistence(directory: directory)
        persistence.save(store.snapshot())

        let restored = AgentSessionStore(localHost: { "mac" })
        restored.restore(try #require(persistence.load()), isRunning: { _ in true })
        var event = HookEvent(kind: .postToolUse, sessionID: "s", toolName: "Read", agent: .antigravity, pid: 1)
        event.model = "Gemini Flash"
        restored.apply(event)
        #expect(restored.sessions.first?.details.model == "Gemini 3 Pro")
    }

    @Test func restoredSessionsAndCostsAreNotAnnouncedOrCountedAgain() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pid = getpid()
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "go", pid: pid))
        store.apply(HookEvent(kind: .stop, sessionID: "s", pid: pid))
        var snapshot = store.snapshot()
        var costs = CostTracker()
        costs.record(sessionID: "s", cost: 12, at: .now)
        snapshot.costs = costs
        SessionPersistence(directory: directory).save(snapshot)

        let controller = AgentsController(token: "t", home: directory, port: 0, alerts: .silent, storageDirectory: directory)
        await controller.start()
        defer { Task { await controller.stop() } }
        #expect(controller.store.sessions.map(\.id) == ["s"])
        #expect(controller.sessionsDidChange() == nil)
        #expect(controller.dailyCost == 12)
        controller.usage.record(sessionID: "s", cost: 12.5)
        #expect(controller.dailyCost == 12.5)
    }
}
