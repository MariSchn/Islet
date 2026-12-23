import Foundation
import Testing
@testable import AgentsPlugin

struct PiExtensionTests {
    private static let node = ["/opt/homebrew/bin/node", "/usr/local/bin/node"].first(where: FileManager.default.isExecutableFile(atPath:))

    private func makeInstaller(port: UInt16 = 7365) -> HookInstaller {
        HookInstaller(agent: .pi, directory: FileManager.default.temporaryDirectory.appending(path: "PiExtensionTests." + UUID().uuidString), port: port, token: "secret")
    }

    @Test func installsTheExtensionNextToOthersWithoutTouchingTheSettings() throws {
        let installer = makeInstaller()
        defer { try? FileManager.default.removeItem(at: installer.directory) }
        let other = installer.directory.appending(path: "extensions/other.js")
        try FileManager.default.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "// other".write(to: other, atomically: true, encoding: .utf8)
        try #"{"theme":"dark"}"#.write(to: installer.settingsURL, atomically: true, encoding: .utf8)
        #expect(!installer.isInstalled)
        #expect(!installer.needsUpgrade)

        try installer.install()
        #expect(installer.isInstalled)
        try "// outdated".write(to: installer.scriptURL, atomically: true, encoding: .utf8)
        #expect(!installer.isInstalled)
        #expect(installer.needsUpgrade)
        try installer.install()
        #expect(installer.isInstalled)

        try installer.uninstall()
        #expect(!installer.isInstalled)
        #expect(!installer.needsUpgrade)
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.deletingLastPathComponent().path) == ["other.js"])
        #expect(try String(contentsOf: installer.settingsURL, encoding: .utf8) == #"{"theme":"dark"}"#)
    }

    @Test(.enabled(if: node != nil, "Running the extension needs Node.js"))
    func extensionReportsSessionsWithAUserInterface() async throws {
        let received = HookServerTests.Received()
        let updates = HookServerTests.ReceivedUpdates()
        let port = try HookServerTests().freePort()
        let server = HookServer(port: port, token: "secret") { update in
            await updates.add(update)
        } handler: { event in
            await received.add(event)
            return .empty
        }
        try await server.start()
        defer { Task { await server.stop() } }
        let installer = makeInstaller(port: port)
        defer { try? FileManager.default.removeItem(at: installer.directory) }
        try installer.install()

        let driver = installer.directory.appending(path: "driver.mjs")
        try """
        const { default: extension } = await import(process.argv[2]);
        const handlers = {};
        extension({ on: (name, handler) => { handlers[name] = handler; } });
        const session = {
          hasUI: true, cwd: "/tmp/islet", model: { name: "Opus" }, thinkingLevel: "high",
          isIdle: () => false, getContextUsage: () => ({ percent: 12 }),
          sessionManager: { getSessionId: () => "s", getSessionName: () => "Greeting" },
        };
        function run(ctx) {
          handlers.session_start({ reason: "startup" }, ctx);
          handlers.ui_prompt_start({ title: "Pick a theme" }, { ...ctx, isIdle: () => true });
          handlers.ui_prompt_end({}, ctx);
          handlers.input({ text: "/greet Sam" }, ctx);
          handlers.before_agent_start({ messageType: "user", prompt: "Say hello to Sam" }, ctx);
          handlers.tool_execution_start({ toolCallId: "1", toolName: "edit", args: { path: "/tmp/islet/a.txt" } }, ctx);
          handlers.ui_prompt_start({ title: "Allow this edit?\\n  a.txt" }, ctx);
          handlers.ui_prompt_end({}, ctx);
          handlers.tool_execution_end({ toolCallId: "1", isError: true }, ctx);
          handlers.agent_settled({ aborted: true }, ctx);
          handlers.turn_end({ message: { stopReason: "error", errorMessage: "Overloaded" } }, ctx);
          handlers.agent_settled({ aborted: false }, ctx);
          return handlers.session_shutdown({ reason: "quit" }, ctx);
        }
        await run({ ...session, hasUI: false });
        await run(session);
        """.write(to: driver, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = Self.node.map { URL(filePath: $0) }
        process.arguments = [driver.path, installer.scriptURL.path]
        process.environment = ["PATH": "/usr/bin:/bin", "__CFBundleIdentifier": "com.mitchellh.ghostty"]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }

        let events = await received.events
        #expect(events.map(\.kind) == [.userPromptSubmit, .preToolUse, .notification, .elicitationResult, .postToolUseFailure, .stop, .stopFailure, .sessionEnd])
        #expect(events.allSatisfy { $0.agent == .pi && $0.sessionID == "s" && $0.cwd == "/tmp/islet" && $0.pid == process.processIdentifier && $0.terminal == TerminalApp(identifier: "com.mitchellh.ghostty") })
        try #require(events.count == 8)
        #expect(events[0].prompt == "/greet Sam")
        #expect(events[1].activityDescription == "Edit a.txt")
        #expect(events[2].message == "Allow this edit? a.txt")
        #expect(events[4].activityDescription == "Edit a.txt")
        #expect(events[5].isInterruption)
        #expect(events[6].failureDescription == "Overloaded")
        #expect(await updates.updates.first == StatusLineUpdate(sessionID: "s", sessionName: "Greeting", details: SessionDetails(contextPercentage: 12, model: "Opus", effort: "high")))
    }
}
