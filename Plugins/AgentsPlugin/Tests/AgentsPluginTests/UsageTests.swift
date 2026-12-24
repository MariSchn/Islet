import Foundation
import IsletCore
import Testing
@testable import AgentsPlugin

struct UsageTests {
    @Test func decodesTheStatusLineInput() throws {
        let update = try StatusLineUpdate.decode(Data(#"{"session_id":"s1","session_name":"islet main","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1738425600},"seven_day":{"used_percentage":41,"resets_at":1738857600}},"model":{"id":"claude-opus-5-5"}}"#.utf8))
        #expect(update.sessionID == "s1")
        #expect(update.sessionName == "islet main")
        #expect(update.usage == UsageLimits(
            fiveHour: UsageWindow(utilization: 23.5, resetsAt: Date(timeIntervalSince1970: 1_738_425_600)),
            sevenDay: UsageWindow(utilization: 41, resetsAt: Date(timeIntervalSince1970: 1_738_857_600))
        ))

        let partial = try StatusLineUpdate.decode(Data(#"{"session_id":"s1","session_name":"","rate_limits":{"seven_day":{"used_percentage":2}}}"#.utf8))
        #expect(partial.sessionName == nil)
        #expect(partial.usage == UsageLimits(fiveHour: nil, sevenDay: UsageWindow(utilization: 2, resetsAt: nil)))

        #expect(try StatusLineUpdate.decode(Data(#"{"session_id":"s1"}"#.utf8)).usage == nil)
        let implausible = try StatusLineUpdate.decode(Data(#"{"session_id":"s1","rate_limits":{"five_hour":{"used_percentage":5,"resets_at":1e300},"seven_day":{"used_percentage":5,"resets_at":-3}}}"#.utf8))
        #expect(implausible.usage == UsageLimits(fiveHour: UsageWindow(utilization: 5, resetsAt: nil), sevenDay: UsageWindow(utilization: 5, resetsAt: nil)))
        #expect(throws: (any Error).self) { try StatusLineUpdate.decode(Data(#"{"session_name":"x"}"#.utf8)) }
        #expect(throws: (any Error).self) { try StatusLineUpdate.decode(Data("[]".utf8)) }
    }

    @Test func decodesTheUsageClaudeCodeCaches() throws {
        let json = #"{"numStartups":3,"cachedUsageUtilization":{"fetchedAtMs":1795871645938,"accountUuid":"a","utilization":{"five_hour":{"utilization":7,"resets_at":"2026-11-28T15:39:59.846272+00:00"},"seven_day":{"utilization":80.5,"resets_at":null},"seven_day_opus":null}}}"#
        let cached = try #require(UsageLimits.cached(in: Data(json.utf8)))
        #expect(cached.fetchedAt == Date(timeIntervalSince1970: 1_795_871_645.938))
        #expect(cached.usage.fiveHour?.utilization == 7)
        let resetsAt = try #require(cached.usage.fiveHour?.resetsAt)
        #expect(abs(resetsAt.timeIntervalSince1970 - 1_795_880_399.846) < 0.001)
        #expect(cached.usage.sevenDay == UsageWindow(utilization: 80.5, resetsAt: nil))

        #expect(UsageLimits.cached(in: Data(#"{"numStartups":3}"#.utf8)) == nil)
        #expect(UsageLimits.cached(in: Data(#"{"cachedUsageUtilization":{"fetchedAtMs":1,"utilization":{"five_hour":null,"seven_day":null}}}"#.utf8)) == nil)
        #expect(UsageLimits.cached(in: Data("[]".utf8)) == nil)
    }

    @MainActor
    @Test func theMonitorKeepsTheTimeOfTheNewestReport() {
        let clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        let weekly = UsageWindow(utilization: 40, resetsAt: clock.addingTimeInterval(86_400))
        monitor.receive(UsageLimits(fiveHour: nil, sevenDay: weekly), from: .claudeCode, asOf: clock.addingTimeInterval(-3600))
        #expect(monitor.updatedAt[.claudeCode] == clock.addingTimeInterval(-3600))

        monitor.receive(UsageLimits(fiveHour: nil, sevenDay: weekly), from: .claudeCode)
        #expect(monitor.updatedAt[.claudeCode] == clock)

        monitor.receive(UsageLimits(fiveHour: nil, sevenDay: UsageWindow(utilization: 45, resetsAt: weekly.resetsAt)), from: .claudeCode, asOf: clock.addingTimeInterval(-60))
        #expect(monitor.updatedAt[.claudeCode] == clock)
        #expect(monitor.usage(of: .claudeCode)?.sevenDay?.utilization == 45)
    }

    @MainActor
    @Test func anOldCheckFromBeforeAWindowStartedDoesNotReplaceIt() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        let running = UsageLimits(fiveHour: UsageWindow(utilization: 62, resetsAt: clock.addingTimeInterval(3600)), sevenDay: .unused)
        let unused = UsageLimits(fiveHour: .unused, sevenDay: .unused)
        monitor.receive(unused, from: .claudeCode, asOf: clock.addingTimeInterval(-7200))
        monitor.receive(running, from: .claudeCode)
        monitor.receive(unused, from: .claudeCode, asOf: clock.addingTimeInterval(-7200))
        #expect(monitor.usage(of: .claudeCode) == running)

        clock += 120
        monitor.receive(unused, from: .claudeCode, asOf: clock)
        #expect(monitor.usage(of: .claudeCode) == unused)
    }

    @MainActor
    @Test func onlyANewerCheckLowersLimitsThatWereResetEarly() {
        let clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        let fiveHour = UsageWindow(utilization: 97, resetsAt: clock.addingTimeInterval(3600))
        let weekly = UsageWindow(utilization: 73, resetsAt: clock.addingTimeInterval(86_400))
        monitor.receive(UsageLimits(fiveHour: fiveHour, sevenDay: weekly), from: .claudeCode, asOf: clock.addingTimeInterval(-60))

        let reset = UsageLimits(fiveHour: nil, sevenDay: UsageWindow(utilization: 0, resetsAt: weekly.resetsAt))
        monitor.receive(reset, from: .claudeCode, asOf: clock.addingTimeInterval(-90))
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: fiveHour, sevenDay: weekly))

        monitor.receive(reset, from: .claudeCode, asOf: clock.addingTimeInterval(-30))
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: .unused, sevenDay: reset.sevenDay))
    }

    @MainActor
    @Test func anIdleSessionRepeatingItsStatusLineIsNoNewReport() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var clock = start
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        let old = UsageLimits(fiveHour: UsageWindow(utilization: 97, resetsAt: start.addingTimeInterval(3600)), sevenDay: nil)
        let reset = UsageLimits(fiveHour: UsageWindow(utilization: 0, resetsAt: start.addingTimeInterval(3600)), sevenDay: nil)
        monitor.receive(old, fromStatusLineOf: "idle", cost: 2)
        #expect(monitor.updatedAt[.claudeCode] == start)
        monitor.receive(reset, from: .claudeCode, asOf: start.addingTimeInterval(60))

        clock = start.addingTimeInterval(90)
        monitor.receive(old, fromStatusLineOf: "idle", cost: 2)
        #expect(monitor.updatedAt[.claudeCode] == start.addingTimeInterval(60))
        #expect(monitor.usage(of: .claudeCode)?.fiveHour == reset.fiveHour)

        monitor.receive(reset, fromStatusLineOf: "working", cost: 1)
        clock = start.addingTimeInterval(120)
        monitor.receive(reset, fromStatusLineOf: "working", cost: 1.5)
        #expect(monitor.updatedAt[.claudeCode] == clock)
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
        while monitor.usage(of: .claudeCode) == nil {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: .unused, sevenDay: UsageWindow(utilization: 12, resetsAt: nil)))
        #expect(monitor.updatedAt[.claudeCode] == Date(timeIntervalSince1970: 1_000_000))
        #expect(disabled.usage(of: .claudeCode) == nil)
    }

    @MainActor
    @Test func theMonitorAsksForLimitsThatAreOlderThanAMinute() async throws {
        actor Checks {
            var count = 0
            func next() -> Double {
                count += 1
                return Double(count)
            }
        }
        let start = Date(timeIntervalSince1970: 1_000_000)
        var clock = start
        let checks = Checks()
        let monitor = UsageMonitor(isEnabled: true, now: { clock }, check: { _ in
            (UsageLimits(fiveHour: UsageWindow(utilization: await checks.next(), resetsAt: nil), sevenDay: nil), start)
        })
        func waitForLimits(_ utilization: Double) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while monitor.usage(of: .claudeCode)?.fiveHour?.utilization != utilization {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        monitor.refresh(.claudeCode)
        monitor.refresh(.claudeCode)
        try await waitForLimits(1)
        #expect(monitor.updatedAt[.claudeCode] == start)

        clock = start.addingTimeInterval(90)
        monitor.receive(UsageLimits(fiveHour: UsageWindow(utilization: 50, resetsAt: nil), sevenDay: nil), from: .claudeCode)
        clock = start.addingTimeInterval(140)
        monitor.refresh(.claudeCode)
        clock = start.addingTimeInterval(150)
        monitor.isEnabled = false
        monitor.refresh(.claudeCode)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await checks.count == 1)

        monitor.isEnabled = true
        monitor.refresh(.claudeCode)
        try await waitForLimits(2)
    }

    @Test func hiddenLimitsAreDroppedAndTheBarDisappearsWithoutAny() {
        let usage = UsageLimits(fiveHour: UsageWindow(utilization: 10, resetsAt: nil), sevenDay: UsageWindow(utilization: 50, resetsAt: nil))
        var display = DisplaySettings()
        #expect(display.visibleLimits(usage).map(\.window) == [usage.fiveHour, usage.sevenDay])
        display.showsFiveHourLimit = false
        #expect(display.visibleLimits(usage).map(\.window) == [usage.sevenDay])
        display.showsWeeklyLimit = false
        #expect(display.visibleLimits(usage).isEmpty)
        display.showsFiveHourLimit = true
        #expect(display.visibleLimits(UsageLimits(fiveHour: nil, sevenDay: usage.sevenDay)).isEmpty)
        #expect(AgentUsage(agent: .codex, limits: [], updatedAt: nil) == nil)
    }

    @Test(arguments: [(30, 84, "5-hour limit"), (0, 84, "Weekly limit"), (30, 100, "Weekly limit"), (0, 0, "5-hour limit")])
    func theFiveHourLimitHasPriorityWhileItIsInUse(fiveHour: Double, weekly: Double, shown: String) {
        let limits = DisplaySettings().visibleLimits(UsageLimits(fiveHour: UsageWindow(utilization: fiveHour, resetsAt: nil), sevenDay: UsageWindow(utilization: weekly, resetsAt: nil)))
        #expect(AgentUsage(agent: .claudeCode, limits: limits, updatedAt: nil)?.headline.name == shown)
    }

    @Test(arguments: DisplaySettings.UsagePriority.allCases)
    func theUsedUpLimitThatResetsLastIsShown(priority: DisplaySettings.UsagePriority) {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let limits = DisplaySettings().visibleLimits(UsageLimits(fiveHour: UsageWindow(utilization: 100, resetsAt: now.addingTimeInterval(3600)), sevenDay: UsageWindow(utilization: 100, resetsAt: now.addingTimeInterval(86_400))))
        #expect(AgentUsage(agent: .claudeCode, limits: limits, priority: priority, updatedAt: nil)?.headline.name == "Weekly limit")
    }

    @Test func theSummaryHasEveryLimitAndTheAgeOfOldValues() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let usage = try #require(AgentUsage(agent: .codex, limits: [
            AgentUsage.Limit(name: "5-hour limit", window: UsageWindow(utilization: 83.6, resetsAt: now.addingTimeInterval(7260))),
            AgentUsage.Limit(name: "Weekly limit", window: .unused),
        ], updatedAt: now))

        let lines = usage.summary(at: now).split(separator: "\n")
        #expect(lines.count == 3)
        #expect(lines[0] == "Codex")
        #expect(lines[1].hasPrefix("5-hour limit: 84% used, resets in 2"))
        #expect(lines[2] == "Weekly limit: 0% used")

        #expect(!usage.isStale(at: now.addingTimeInterval(599)))
        #expect(usage.isStale(at: now.addingTimeInterval(600)))
        #expect(usage.summary(at: now.addingTimeInterval(600)).split(separator: "\n").last?.hasPrefix("Updated ") == true)
    }

    @MainActor
    @Test func olderReportsFromIdleSessionsNeverWinOverNewerOnes() {
        let clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        let current = clock.addingTimeInterval(3600)
        let weekly = UsageWindow(utilization: 40, resetsAt: clock.addingTimeInterval(86_400))
        monitor.receive(UsageLimits(fiveHour: UsageWindow(utilization: 60, resetsAt: current), sevenDay: weekly), from: .claudeCode)

        monitor.receive(UsageLimits(fiveHour: UsageWindow(utilization: 10, resetsAt: current.addingTimeInterval(-5 * 3600)), sevenDay: weekly), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode)?.fiveHour?.utilization == 60)

        monitor.receive(UsageLimits(fiveHour: UsageWindow(utilization: 55, resetsAt: current.addingTimeInterval(1)), sevenDay: weekly), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode)?.fiveHour?.utilization == 60)

        monitor.receive(UsageLimits(fiveHour: nil, sevenDay: weekly), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode)?.fiveHour?.utilization == 60)

        let next = UsageWindow(utilization: 3, resetsAt: current.addingTimeInterval(5 * 3600))
        monitor.receive(UsageLimits(fiveHour: next, sevenDay: weekly), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode)?.fiveHour == next)
    }

    @MainActor
    @Test func theMonitorShowsResetWindowsAsUnusedUntilTheNextReport() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let monitor = UsageMonitor(isEnabled: true, now: { clock })
        #expect(monitor.usage(of: .claudeCode) == nil)
        monitor.receive(UsageLimits(fiveHour: nil, sevenDay: nil), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode) == nil)

        let fiveHour = UsageWindow(utilization: 30, resetsAt: clock.addingTimeInterval(60))
        let sevenDay = UsageWindow(utilization: 10, resetsAt: clock.addingTimeInterval(3600))
        monitor.receive(UsageLimits(fiveHour: fiveHour, sevenDay: sevenDay), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: fiveHour, sevenDay: sevenDay))

        clock = clock.addingTimeInterval(120)
        let unused = UsageWindow.unused
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: unused, sevenDay: sevenDay))

        monitor.receive(UsageLimits(fiveHour: nil, sevenDay: sevenDay), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: unused, sevenDay: sevenDay))

        clock = clock.addingTimeInterval(3600)
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: unused, sevenDay: unused))

        let fresh = UsageWindow(utilization: 5, resetsAt: clock.addingTimeInterval(5 * 3600))
        monitor.receive(UsageLimits(fiveHour: fresh, sevenDay: nil), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: fresh, sevenDay: unused))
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
        #expect(monitor.usage(of: .claudeCode) == nil)

        clock = clock.addingTimeInterval(120)
        #expect(monitor.antigravityQuota?.buckets.map(\.window) == [thirdParty.window, .unused])
    }
}
