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

    @Test func codexAnswersThroughItsAppServerAndIsStoppedAfterwards() async throws {
        let script = #"""
        [ "$1" = app-server ] || exit 1
        read -r initialize; read -r initialized; read -r request
        case "$request" in *'"method":"account/rateLimits/read"'*) ;; *) exit 1 ;; esac
        echo '{"id":0,"result":{"userAgent":"codex"}}'
        echo '{"method":"skills/changed","params":{}}'
        echo '{"id":1,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":58,"windowDurationMins":300,"resetsAt":1798035767},"secondary":{"usedPercent":49,"windowDurationMins":10080,"resetsAt":null}}}}'
        cat > /dev/null
        touch "$0.stopped"
        """#
        try await withHome(command: "codex", script: script) { home in
            let report = try #require(await UsageCheck.run(for: .codex, home: home))
            #expect(report.usage == UsageLimits(
                fiveHour: UsageWindow(utilization: 58, resetsAt: Date(timeIntervalSince1970: 1_798_035_767)),
                sevenDay: UsageWindow(utilization: 49, resetsAt: nil)
            ))
            let deadline = ContinuousClock.now + .seconds(5)
            while !FileManager.default.fileExists(atPath: home.appending(path: ".local/bin/codex.stopped").path) {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    @Test func toolsFindTheProgramsInstalledNextToThem() async throws {
        let script = #"""
        case "$PATH" in "${0%/claude}":/opt/homebrew/bin:/usr/local/bin:*/usr/bin*) ;; *) exit 1 ;; esac
        printf '{"cachedUsageUtilization":{"fetchedAtMs":1000,"utilization":{"five_hour":{"utilization":1,"resets_at":null}}}}' > "${0%/.local/bin/claude}/.claude.json"
        """#
        try await withHome(command: "claude", script: script) { home in
            #expect(await UsageCheck.run(for: .claudeCode, home: home) != nil)
        }
    }

    @Test(arguments: ["exit 1", #"echo '{"id":1,"error":{"code":-32600,"message":"codex account authentication required to read rate limits"}}'"#])
    func codexWithoutLimitsIsIgnored(script: String) async throws {
        try await withHome(command: "codex", script: script) { home in
            #expect(await UsageCheck.run(for: .codex, home: home) == nil)
        }
    }
}
