import Foundation
import Testing
@testable import AgentsPlugin

struct UsageCheckTests {
    private func withHome(command: String, script: String, _ body: (URL) async throws -> Void) async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "UsageCheckTests." + UUID().uuidString, directoryHint: .isDirectory)
        let directory = home.appending(path: ".local/bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try #require(FileManager.default.createFile(atPath: directory.appending(path: command).path, contents: Data("#!/bin/sh\n\(script)\n".utf8), attributes: [.posixPermissions: 0o700]))
        try await body(home)
    }

    @Test func claudeCodeUpdatesTheCacheTheLimitsAreReadFrom() async throws {
        let script = #"""
        [ "$1 $2" = "-p /usage" ] || exit 1
        printf '{"cachedUsageUtilization":{"fetchedAtMs":1000000000,"utilization":{"five_hour":{"utilization":64,"resets_at":null}}}}' > "${0%/.local/bin/claude}/.claude.json"
        """#
        try await withHome(command: "claude", script: script) { home in
            let report = try #require(await UsageCheck.run(for: .claudeCode, home: home))
            #expect(report.usage == UsageLimits(fiveHour: UsageWindow(utilization: 64, resetsAt: nil), sevenDay: nil))
            #expect(report.fetchedAt == Date(timeIntervalSince1970: 1_000_000))
        }
        try await withHome(command: "claude", script: "exit 1") { home in
            #expect(await UsageCheck.run(for: .claudeCode, home: home) == nil)
        }
    }
}
