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
        let settings = installer.directory.appending(path: "settings.json")
        try #"{"theme":"dark"}"#.write(to: settings, atomically: true, encoding: .utf8)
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
        #expect(try String(contentsOf: settings, encoding: .utf8) == #"{"theme":"dark"}"#)
    }

    @Test(.enabled(if: node != nil, "Running the extension needs Node.js"))
    func extensionReportsSessionsWithAUserInterface() async throws {
        let (events, updates, pid) = try await run("""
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
          handlers.turn_end({ message: { stopReason: "error", errorMessage: "Overloaded", content: [] } }, ctx);
          handlers.agent_settled({ aborted: false }, ctx);
          handlers.turn_end({ message: { stopReason: "stop", content: [{ type: "thinking", thinking: "Hm" }, { type: "text", text: "Hello Sam" }] } }, ctx);
          handlers.agent_settled({ aborted: false }, ctx);
          return handlers.session_shutdown({ reason: "quit" }, ctx);
        }
        await run({ ...session, hasUI: false });
        await run(session);
        """)
        #expect(events.map(\.kind) == [.userPromptSubmit, .preToolUse, .notification, .elicitationResult, .postToolUseFailure, .stop, .stopFailure, .stop, .sessionEnd])
        #expect(events.allSatisfy { $0.agent == .pi && $0.sessionID == "s" && $0.cwd == "/tmp/islet" && $0.pid == pid && $0.terminal == TerminalApp(identifier: "com.mitchellh.ghostty") })
        let host = await AgentSessionStore.localHostName
        #expect(events.allSatisfy { $0.host == host })
        try #require(events.count == 9)
        #expect(events[0].prompt == "/greet Sam")
        #expect(events[1].activityDescription == "Edit a.txt")
        #expect(events[2].message == "Allow this edit? a.txt")
        #expect(events[4].activityDescription == "Edit a.txt")
        #expect(events[5].isInterruption)
        #expect(events[6].failureDescription == "Overloaded")
        #expect(events[7].lastAssistantMessage == "Hello Sam")
        #expect(updates.first == StatusLineUpdate(sessionID: "s", sessionName: "Greeting", details: SessionDetails(contextPercentage: 12, model: "Opus", effort: "high", branch: "main", costUSD: 0.75), agent: .pi))
    }

    @Test(.enabled(if: node != nil, "Running the extension needs Node.js"), arguments: [true, false])
    func extensionOnlyTalksToTheUsersOwnListenerOnLinux(isOwn: Bool) async throws {
        let (events, _, _) = try await run("""
        fs.promises.readFile = async () => `  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid
           0: 0100007F:${port} 0100007F:D431 01 00000000:00000000 00:00000000 00000000 ${process.getuid()} 0 1
           1: 0100007F:${port} 00000000:0000 0A 00000000:00000000 00:00000000 00000000 ${process.getuid() + \(isOwn ? 0 : 1)} 0 2`;
        syncBuiltinESMExports();
        await handlers.session_shutdown({ reason: "quit" }, session);
        """)
        #expect(events.map(\.kind) == (isOwn ? [.sessionEnd] : []))
    }

    @Test(.enabled(if: node != nil, "Running the extension needs Node.js"))
    func extensionReportsSessionsWithoutPs() async throws {
        let (events, _, _) = try await run("""
        process.env.PATH = "/nonexistent";
        handlers.session_start({ reason: "startup" }, session);
        await handlers.session_shutdown({ reason: "quit" }, session);
        """)
        #expect(events.map(\.kind) == [.sessionEnd])
    }

    @Test(.enabled(if: node != nil, "Running the extension needs Node.js"), arguments: [("ghostty", "com.t3tools.t3code"), ("t3code", "t3code")])
    func extensionRecognizesT3CodeWithoutItsApp(program: String, terminal: String) async throws {
        let (events, _, _) = try await run("await handlers.session_shutdown({ reason: \"quit\" }, session);", environment: ["T3CODE_THREAD_ID": "1", "TERM_PROGRAM": program])
        #expect(events.map(\.terminal) == [TerminalApp(identifier: terminal)])
    }

    @Test(.enabled(if: node != nil, "Running the extension needs Node.js"), arguments: [("ghostty", true), ("t3code", false)])
    func extensionReportsTasksThatAnotherAgentDelegated(program: String, isDelegated: Bool) async throws {
        let (events, _, _) = try await run("await handlers.session_shutdown({ reason: \"quit\" }, session);", environment: ["T3CODE_THREAD_ID": "thread:delegated-task:command%3A1", "TERM_PROGRAM": program])
        #expect(events.map(\.isDelegated) == [isDelegated])
    }

    @Test(.enabled(if: node != nil, "Running the extension needs Node.js"))
    func extensionIgnoresTheHiddenSessionsOfT3Code() async throws {
        _ = try await run("""
        const names = [];
        process.env.T3_PI_CACHE_SESSION_ID = "s";
        extension({ on: (name) => names.push(name) });
        process.exitCode = names.length;
        """)
    }

    private func run(_ script: String, environment: [String: String] = ["__CFBundleIdentifier": "com.mitchellh.ghostty"]) async throws -> (events: [HookEvent], updates: [StatusLineUpdate], pid: Int32) {
        let received = HookServerTests.Received()
        let updates = HookServerTests.ReceivedUpdates()
        let port = HookServerTests().freePort()
        let server = HookServer(port: port, token: "secret") { update in
            await updates.add(update)
        } handler: { event in
            await received.add(event)
            return .empty
        }
        await server.start()
        defer { Task { await server.stop() } }
        let installer = makeInstaller(port: port)
        defer { try? FileManager.default.removeItem(at: installer.directory) }
        try installer.install()

        let driver = installer.directory.appending(path: "driver.mjs")
        try ("""
        import fs from "node:fs";
        import { syncBuiltinESMExports } from "node:module";
        const { default: extension } = await import(process.argv[2]);
        const port = "\(String(format: "%04X", port))";
        const handlers = {};
        extension({
          on: (name, handler) => { handlers[name] = handler; },
          exec: async (command, args, { cwd }) => ({ stdout: [command, ...args, cwd].join(" ") === "git branch --show-current /tmp/islet" ? "main\\n" : "" }),
        });
        const session = {
          hasUI: true, cwd: "/tmp/islet", model: { name: "Opus" }, thinkingLevel: "high",
          isIdle: () => false, getContextUsage: () => ({ percent: 12 }),
          sessionManager: {
            getSessionId: () => "s", getSessionName: () => "Greeting",
            getEntries: () => [{ message: { role: "user" } }, { message: { usage: { cost: { total: 0.5 } } } }, { usage: { cost: { total: 0.25 } } }, { type: "custom" }],
          },
        };

        """ + script).write(to: driver, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = Self.node.map { URL(filePath: $0) }
        process.arguments = [driver.path, installer.scriptURL.path]
        process.environment = environment.merging(["PATH": "/usr/bin:/bin"]) { $1 }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        #expect(process.terminationStatus == 0)
        return (await received.events, await updates.updates, process.processIdentifier)
    }
}
