import Foundation

/// Asks an agent's own command line tool for the current usage limits, so Islet never touches the agent's login.
enum UsageCheck {
    static let timeout: Duration = .seconds(30)

    static func run(for agent: AgentSession.Agent, home: URL) async -> (usage: UsageLimits, fetchedAt: Date)? {
        switch agent {
        case .claudeCode: await claudeCode(home: home)
        case .codex: await codex(home: home)
        case .antigravity, .cursor, .pi: nil
        }
    }

    /// Claude Code prints the limits as text, but also caches them. The flags keep hooks, MCP servers and a saved session out of the check.
    private static func claudeCode(home: URL) async -> (usage: UsageLimits, fetchedAt: Date)? {
        guard let process = process("claude", ["-p", "/usage", "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""], home: home) else { return nil }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        await withCheckedContinuation { continuation in
            process.terminationHandler = { _ in continuation.resume() }
            if !start(process) { continuation.resume() }
        }
        return (try? Data(contentsOf: home.appending(path: ".claude.json"))).flatMap(UsageLimits.cached(in:))
    }

    private struct CodexReply: Decodable {
        struct Result: Decodable {
            var rateLimits: Limits
        }

        struct Limits: Decodable {
            var primary: Window?
            var secondary: Window?

            func window(minutes: Int) -> UsageWindow? {
                [primary, secondary].compactMap { $0 }.first { $0.windowDurationMins == minutes }
                    .map { UsageWindow(utilization: $0.usedPercent, resetsAt: $0.resetsAt.map(Date.init(timeIntervalSince1970:))) }
            }
        }

        struct Window: Decodable {
            var usedPercent: Double
            var windowDurationMins: Int?
            var resetsAt: Double?
        }

        var id: Int
        var result: Result?
    }

    private static let codexRequests = """
        {"id":0,"method":"initialize","params":{"clientInfo":{"name":"islet","title":"Islet","version":"1"}}}
        {"method":"initialized"}
        {"id":1,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}

        """

    private static func codex(home: URL) async -> (usage: UsageLimits, fetchedAt: Date)? {
        guard let process = process("codex", ["app-server"], home: home) else { return nil }
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        guard start(process) else { return nil }
        // Codex exits once its input closes, answered or not.
        let requests = input.fileHandleForWriting
        defer { try? requests.close() }
        // Otherwise writing to a Codex that already exited would end Islet too.
        _ = fcntl(requests.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try requests.write(contentsOf: Data(codexRequests.utf8))
            for try await line in output.fileHandleForReading.bytes.lines {
                guard let reply = try? JSONDecoder().decode(CodexReply.self, from: Data(line.utf8)), reply.id == 1 else { continue }
                guard let limits = reply.result?.rateLimits else { return nil }
                return (UsageLimits(fiveHour: limits.window(minutes: 5 * 60), sevenDay: limits.window(minutes: 7 * 24 * 60)), .now)
            }
        } catch {}
        return nil
    }

    private static func process(_ name: String, _ arguments: [String], home: URL) -> Process? {
        let directories = [home.appending(path: ".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin"]
        guard let path = directories.map({ "\($0)/\(name)" }).first(where: FileManager.default.isExecutableFile) else { return nil }
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        // Tools installed with npm look for node here, which an app started from Finder doesn't have in its PATH.
        let environment = ProcessInfo.processInfo.environment
        process.environment = environment.merging(["PATH": (directories + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")]) { $1 }
        process.currentDirectoryURL = .temporaryDirectory
        process.standardError = FileHandle.nullDevice
        return process
    }

    private static func start(_ process: Process) -> Bool {
        guard (try? process.run()) != nil else { return false }
        Task {
            try? await Task.sleep(for: timeout)
            if process.isRunning { process.terminate() }
            try? await Task.sleep(for: .seconds(5))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        return true
    }
}
