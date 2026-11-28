import Foundation
import IsletCore
import Testing
@testable import AgentsPlugin

struct UsageTests {
    @Test func decodesTheStatusLineInput() throws {
        let update = try StatusLineUpdate.decode(Data(#"{"session_id":"s1","session_name":"islet main","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},"seven_day":{"used_percentage":41,"resets_at":1738857600}},"model":{"id":"claude-opus-5-5"}}"#.utf8))
        #expect(update.sessionID == "s1")
        #expect(update.sessionName == "islet main")
        #expect(update.usage == ClaudeUsage(
            fiveHour: UsageWindow(utilization: 23.5, resetsAt: Date(timeIntervalSince1970: 1_738_425_600)),
            sevenDay: UsageWindow(utilization: 41, resetsAt: Date(timeIntervalSince1970: 1_738_857_600))
        ))

        let partial = try StatusLineUpdate.decode(Data(#"{"session_id":"s1","session_name":"","rate_limits":{"seven_day":{"used_percentage":2}}}"#.utf8))
        #expect(partial.sessionName == nil)
        #expect(partial.usage == ClaudeUsage(fiveHour: nil, sevenDay: UsageWindow(utilization: 2, resetsAt: nil)))

        #expect(try StatusLineUpdate.decode(Data(#"{"session_id":"s1"}"#.utf8)).usage == nil)
        let implausible = try StatusLineUpdate.decode(Data(#"{"session_id":"s1","rate_limits":{"five_hour":{"used_percentage":5,"resets_at":1e300},"seven_day":{"used_percentage":5,"resets_at":-3}}}"#.utf8))
        #expect(implausible.usage == ClaudeUsage(fiveHour: UsageWindow(utilization: 5, resetsAt: nil), sevenDay: UsageWindow(utilization: 5, resetsAt: nil)))
        #expect(throws: (any Error).self) { try StatusLineUpdate.decode(Data(#"{"session_name":"x"}"#.utf8)) }
        #expect(throws: (any Error).self) { try StatusLineUpdate.decode(Data("[]".utf8)) }
    }

    @Test func decodesTheUsageClaudeCodeCaches() throws {
        let json = #"{"numStartups":3,"cachedUsageUtilization":{"fetchedAtMs":1795871645938,"accountUuid":"a","utilization":{"five_hour":{"utilization":7,"resets_at":"2026-11-28T15:39:59.846272+00:00"},"seven_day":{"utilization":80.5,"resets_at":null},"seven_day_opus":null}}}"#
        let cached = try #require(ClaudeUsage.cached(in: Data(json.utf8)))
        #expect(cached.fetchedAt == Date(timeIntervalSince1970: 1_795_871_645.938))
        #expect(cached.usage.fiveHour?.utilization == 7)
        let resetsAt = try #require(cached.usage.fiveHour?.resetsAt)
        #expect(abs(resetsAt.timeIntervalSince1970 - 1_795_880_399.846) < 0.001)
        #expect(cached.usage.sevenDay == UsageWindow(utilization: 80.5, resetsAt: nil))

        #expect(ClaudeUsage.cached(in: Data(#"{"numStartups":3}"#.utf8)) == nil)
        #expect(ClaudeUsage.cached(in: Data(#"{"cachedUsageUtilization":{"fetchedAtMs":1,"utilization":{"five_hour":null,"seven_day":null}}}"#.utf8)) == nil)
        #expect(ClaudeUsage.cached(in: Data("[]".utf8)) == nil)
    }

    @MainActor
    @Test func theMonitorKeepsTheTimeOfTheNewestReport() {
        let clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        let weekly = UsageWindow(utilization: 40, resetsAt: clock.addingTimeInterval(86_400))
        monitor.receive(ClaudeUsage(fiveHour: nil, sevenDay: weekly), asOf: clock.addingTimeInterval(-3600))
        #expect(monitor.updatedAt == clock.addingTimeInterval(-3600))

        monitor.receive(ClaudeUsage(fiveHour: nil, sevenDay: weekly))
        #expect(monitor.updatedAt == clock)

        monitor.receive(ClaudeUsage(fiveHour: nil, sevenDay: UsageWindow(utilization: 45, resetsAt: weekly.resetsAt)), asOf: clock.addingTimeInterval(-60))
        #expect(monitor.updatedAt == clock)
        #expect(monitor.usage?.sevenDay?.utilization == 45)
    }

    @MainActor
    @Test func theMonitorReadsClaudeCodesCacheOnlyWhileEnabled() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "UsageTests." + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: ".claude.json")
        try Data(#"{"cachedUsageUtilization":{"fetchedAtMs":1000000000,"utilization":{"seven_day":{"utilization":12,"resets_at":null}}}}"#.utf8).write(to: file)

        let disabled = UsageMonitor(isEnabled: false)
        disabled.startReadingCache(at: file)
        defer { disabled.stopReadingCache() }
        let monitor = UsageMonitor(isEnabled: true)
        monitor.startReadingCache(at: file)
        defer { monitor.stopReadingCache() }

        let deadline = ContinuousClock.now + .seconds(5)
        while monitor.usage == nil {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(monitor.usage == ClaudeUsage(fiveHour: .unused, sevenDay: UsageWindow(utilization: 12, resetsAt: nil)))
        #expect(monitor.updatedAt == Date(timeIntervalSince1970: 1_000_000))
        #expect(disabled.usage == nil)
    }

    @Test func hiddenLimitsAreDroppedAndTheBarDisappearsWithoutAny() {
        let usage = ClaudeUsage(fiveHour: UsageWindow(utilization: 10, resetsAt: nil), sevenDay: UsageWindow(utilization: 50, resetsAt: nil))
        var display = DisplaySettings()
        #expect(display.visibleUsage(usage) == usage)
        display.showsFiveHourLimit = false
        #expect(display.visibleUsage(usage) == ClaudeUsage(fiveHour: nil, sevenDay: usage.sevenDay))
        display.showsWeeklyLimit = false
        #expect(display.visibleUsage(usage) == nil)
        display.showsFiveHourLimit = true
        #expect(display.visibleUsage(ClaudeUsage(fiveHour: nil, sevenDay: usage.sevenDay)) == nil)
    }

    @MainActor
    @Test func olderReportsFromIdleSessionsNeverWinOverNewerOnes() {
        let clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        let current = clock.addingTimeInterval(3600)
        let weekly = UsageWindow(utilization: 40, resetsAt: clock.addingTimeInterval(86_400))
        monitor.receive(ClaudeUsage(fiveHour: UsageWindow(utilization: 60, resetsAt: current), sevenDay: weekly))

        monitor.receive(ClaudeUsage(fiveHour: UsageWindow(utilization: 10, resetsAt: current.addingTimeInterval(-5 * 3600)), sevenDay: weekly))
        #expect(monitor.usage?.fiveHour?.utilization == 60)

        monitor.receive(ClaudeUsage(fiveHour: UsageWindow(utilization: 55, resetsAt: current.addingTimeInterval(1)), sevenDay: weekly))
        #expect(monitor.usage?.fiveHour?.utilization == 60)

        monitor.receive(ClaudeUsage(fiveHour: nil, sevenDay: weekly))
        #expect(monitor.usage?.fiveHour?.utilization == 60)

        let next = UsageWindow(utilization: 3, resetsAt: current.addingTimeInterval(5 * 3600))
        monitor.receive(ClaudeUsage(fiveHour: next, sevenDay: weekly))
        #expect(monitor.usage?.fiveHour == next)
    }

    @MainActor
    @Test func theMonitorShowsResetWindowsAsUnusedUntilTheNextReport() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        #expect(monitor.usage == nil)
        monitor.receive(ClaudeUsage(fiveHour: nil, sevenDay: nil))
        #expect(monitor.usage == nil)

        let fiveHour = UsageWindow(utilization: 30, resetsAt: clock.addingTimeInterval(60))
        let sevenDay = UsageWindow(utilization: 10, resetsAt: clock.addingTimeInterval(3600))
        monitor.receive(ClaudeUsage(fiveHour: fiveHour, sevenDay: sevenDay))
        #expect(monitor.usage == ClaudeUsage(fiveHour: fiveHour, sevenDay: sevenDay))

        clock = clock.addingTimeInterval(120)
        let unused = UsageWindow.unused
        #expect(monitor.usage == ClaudeUsage(fiveHour: unused, sevenDay: sevenDay))

        monitor.receive(ClaudeUsage(fiveHour: nil, sevenDay: sevenDay))
        #expect(monitor.usage == ClaudeUsage(fiveHour: unused, sevenDay: sevenDay))

        clock = clock.addingTimeInterval(3600)
        #expect(monitor.usage == ClaudeUsage(fiveHour: unused, sevenDay: unused))

        let fresh = UsageWindow(utilization: 5, resetsAt: clock.addingTimeInterval(5 * 3600))
        monitor.receive(ClaudeUsage(fiveHour: fresh, sevenDay: nil))
        #expect(monitor.usage == ClaudeUsage(fiveHour: fresh, sevenDay: unused))
    }

    @MainActor
    @Test func theMonitorKeepsTheLatestAntigravityQuotaAndResetsExpiredBuckets() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        monitor.receive(AntigravityQuota(buckets: []))
        #expect(monitor.antigravityQuota == nil)

        let gemini = AntigravityQuota.Bucket(name: "gemini-weekly", window: UsageWindow(utilization: 40, resetsAt: clock.addingTimeInterval(60)))
        let thirdParty = AntigravityQuota.Bucket(name: "3p-weekly", window: UsageWindow(utilization: 0, resetsAt: clock.addingTimeInterval(3600)))
        monitor.receive(AntigravityQuota(buckets: [thirdParty, gemini]))
        #expect(monitor.antigravityQuota?.buckets.map(\.label) == ["3P", "Gemini"])
        #expect(monitor.usage == nil)

        clock = clock.addingTimeInterval(120)
        #expect(monitor.antigravityQuota?.buckets.map(\.window) == [thirdParty.window, .unused])
    }
}
