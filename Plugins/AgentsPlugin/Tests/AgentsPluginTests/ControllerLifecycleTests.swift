import Foundation
import IsletCore
import IsletTestSupport
import Testing
@testable import AgentsPlugin

@MainActor
@Suite(.serialized)
struct ControllerLifecycleTests {
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ControllerLifecycleTests." + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func turningThePluginOffLeavesPendingRequestsWaitingInTheTerminal() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let port = HookServerTests().freePort()
        let controller = AgentsController(token: "t", home: directory, port: port, alerts: .silent, storageDirectory: directory)
        await controller.start()
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(HookServer.hookPath)")!)
        request.httpMethod = "POST"
        request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
        request.httpBody = Data(#"{"session_id":"s","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"make"}}"#.utf8)
        let hook = Task { [request] in try? await URLSession.shared.data(for: request) }
        try await waitUntil { controller.store.sessions.first?.pendingRequest != nil }

        await controller.stop()
        _ = await hook.value
        try await Task.sleep(for: .milliseconds(100))

        let waiting = AgentSession.State.needsAttention("Waiting for your answer")
        #expect(controller.store.sessions.first?.pendingRequests.isEmpty == true)
        #expect(controller.store.sessions.first?.state == waiting)
        #expect(SessionPersistence(directory: directory).load()?.sessions.first?.state == waiting)
    }

    @Test func turnsDontStayWorkingAfterThePluginWasOff() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = AgentsController(token: "t", home: directory, port: 0, alerts: .silent)
        await controller.start()
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "running", prompt: "build", pid: getpid()))
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "exited", prompt: "build", pid: .max))
        await controller.stop()

        await controller.start()
        #expect(controller.store.sessions.map(\.id) == ["running"])
        #expect(controller.store.sessions.first?.state == .interrupted)
        controller.store.apply(HookEvent(kind: .preToolUse, sessionID: "running", toolName: "Read", pid: getpid()))
        #expect(controller.store.sessions.first?.state == .working)
        await controller.stop()
    }

    @Test func startingRemovesTheHooksThatEarlierVersionsInstalled() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = AgentsController(token: "t", home: directory, port: 0, alerts: .silent)
        let installer = controller.hookInstaller(for: .cursor)
        try installer.install()
        var settings = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: installer.settingsURL)) as? [String: Any])
        var hooks = try #require(settings["hooks"] as? [String: Any])
        hooks["sessionEnd"] = [["command": "'\(installer.scriptURL.path)' 2 SessionEnd"]]
        settings["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: settings).write(to: installer.settingsURL)
        #expect(!installer.isInstalled)

        await controller.start()
        #expect(installer.isInstalled)
        await controller.stop()
    }

    @Test func aPortInUseIsReportedAboveTheSessions() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let port = HookServerTests().freePort()
        let other = HookServer(port: port, token: "other") { _ in .empty }
        await other.start()
        let controller = AgentsController(token: "t", home: directory, port: port, alerts: .silent)
        await controller.start()
        let error = try #require(controller.serverError)
        #expect(controller.listError == nil)
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Build"))
        #expect(controller.listError == error)
        #expect(abs(unusedHeight(of: AgentsPlugin.contentSize(for: controller), showing: AgentsScreen(controller: controller))) <= 1)
        await controller.stop()
        await other.stop()
    }

    @Test func aRejectedT3KeyIsReportedAboveTheSessionsUntilItIsReplaced() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let port = HookServerTests().freePort()
        let http = LocalHTTPServer(port: port)
        try await http.start { $0.path == "/.well-known/t3/environment" ? .json(200, #"{"label":"node1"}"#) : .json(401) }
        let expired = try #require(T3Server(line: "http://127.0.0.1:\(port)/mcp node1 expired"))
        let controller = AgentsController(token: "t", home: directory, port: 0, alerts: .silent, t3Servers: [expired])
        await controller.start()
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Build"))
        try await waitUntil { controller.listError?.contains("node1") == true }

        let renewed = try #require(T3Server(line: "http://127.0.0.1:\(port)/mcp node1 renewed"))
        controller.connect(to: renewed)
        #expect(controller.t3Connections.map(\.server) == [renewed])
        #expect(controller.listError == nil)
        try await waitUntil { controller.listError != nil }

        let connection = controller.t3Connections[0]
        controller.store.updateT3Session(try #require(T3Thread.make().session(on: "node1", of: connection.id, in: nil)))
        controller.disconnect(connection)
        #expect(controller.t3Connections.isEmpty)
        #expect(connection.status == .connecting)
        #expect(controller.store.sessions.map(\.id) == ["a"])
        await controller.stop()
        await http.stop()
    }

    @Test func costsReportedOnlyThroughTheStatusLineAreNotCountedAgainAfterARelaunch() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let noon = try #require(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now))
        let first = AgentsController(token: "t", home: directory, port: 0, alerts: .silent, usage: UsageMonitor(now: { noon }), storageDirectory: directory)
        first.usage.record(sessionID: "status-line-only", cost: 5, sessionDuration: .seconds(60))
        await first.stop()

        let second = AgentsController(token: "t", home: directory, port: 0, alerts: .silent, usage: UsageMonitor(now: { noon }), storageDirectory: directory)
        await second.start()
        #expect(second.dailyCost == 5)
        second.usage.record(sessionID: "status-line-only", cost: 5.5, sessionDuration: .seconds(120))
        #expect(second.dailyCost == 5.5)
        await second.stop()
    }

    @Test func aFinishedReplyRefreshesTheLimitsOfItsAgent() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let port = HookServerTests().freePort()
        let limits = UsageLimits(fiveHour: UsageWindow(utilization: 64, resetsAt: nil), sevenDay: .unused)
        let controller = AgentsController(token: "t", home: directory, port: port, alerts: .silent, usage: UsageMonitor(isEnabled: true, check: { _ in (limits, .now) }))
        await controller.start()
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(HookServer.hookPath)")!)
        request.httpMethod = "POST"
        request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
        for event in ["UserPromptSubmit", "Stop"] {
            #expect(controller.visibleUsage.isEmpty)
            request.httpBody = Data(#"{"session_id":"s","hook_event_name":"\#(event)"}"#.utf8)
            _ = try await URLSession.shared.data(for: request)
        }
        try await waitUntil { controller.usage.usage(of: .claudeCode) == limits }
        #expect(controller.visibleUsage.map(\.agent) == [.claudeCode])
        await controller.stop()
    }

    @Test func onlyClaudeCodeSessionsCountTowardsTheDailyCost() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let port = HookServerTests().freePort()
        let controller = AgentsController(token: "t", home: directory, port: port, alerts: .silent)
        await controller.start()
        for agent in ["pi", "antigravity", "claude-code"] {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(HookServer.statusLinePath)")!)
            request.httpMethod = "POST"
            request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
            request.setValue(agent, forHTTPHeaderField: "X-Islet-Agent")
            request.httpBody = Data(#"{"session_id":"\#(agent)","cost":{"total_cost_usd":2}}"#.utf8)
            _ = try await URLSession.shared.data(for: request)
        }
        #expect(controller.dailyCost == 2)
        await controller.stop()
    }

    @Test func aContextAlertComesAfterANeedsYouAnnouncement() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let controller = AgentsController(token: "t", home: directory, port: 0, alerts: .silent)
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Deploy"))
        controller.sessionsDidChange()

        controller.store.apply(HookEvent(kind: .notification, sessionID: "a", message: "Claude needs your permission", notificationType: "permission_prompt"))
        controller.store.applyStatusLine(StatusLineUpdate(sessionID: "a", details: SessionDetails(contextPercentage: 90)))
        let announcement = try #require(controller.sessionsDidChange())

        #expect(announcement.priority == .attention)
        #expect(announcement.text.hasSuffix("Claude needs your permission"))
        #expect(controller.sessionsDidChange()?.text.hasSuffix("context 90% full") == true)
        #expect(controller.sessionsDidChange() == nil)
    }
}
