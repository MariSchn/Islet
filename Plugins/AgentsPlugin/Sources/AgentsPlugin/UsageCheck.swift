import Foundation

/// Asks an agent's own command line tool for the current usage limits, so Islet never touches the agent's login.
enum UsageCheck {
    static let timeout: Duration = .seconds(30)

    static func run(for agent: AgentSession.Agent, home: URL) async -> (usage: UsageLimits, fetchedAt: Date)? {
        switch agent {
        case .claudeCode: await claudeCode(home: home)
        case .codex, .antigravity, .cursor, .pi: nil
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

    private static func process(_ name: String, _ arguments: [String], home: URL) -> Process? {
        let directories = [home.appending(path: ".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin"]
        guard let path = directories.map({ "\($0)/\(name)" }).first(where: FileManager.default.isExecutableFile) else { return nil }
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.currentDirectoryURL = .temporaryDirectory
        process.standardError = FileHandle.nullDevice
        return process
    }

    private static func start(_ process: Process) -> Bool {
        guard (try? process.run()) != nil else { return false }
        Task {
            try? await Task.sleep(for: timeout)
            if process.isRunning { process.terminate() }
        }
        return true
    }
}
