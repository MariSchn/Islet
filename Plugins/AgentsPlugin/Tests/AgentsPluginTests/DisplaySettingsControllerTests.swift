import Foundation
import IsletCore
import Testing
@testable import AgentsPlugin

@MainActor
struct DisplaySettingsControllerTests {
    private func makeController() -> AgentsController {
        let directory = FileManager.default.temporaryDirectory.appending(path: "DisplaySettingsControllerTests." + UUID().uuidString)
        let usage = UsageMonitor(isEnabled: true)
        usage.receive(UsageLimits(fiveHour: UsageWindow(utilization: 40, resetsAt: nil), sevenDay: UsageWindow(utilization: 10, resetsAt: nil)), from: .claudeCode)
        return AgentsController(token: "t", home: directory, port: 0, alerts: .silent, showsUsage: true, usage: usage)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }

    @Test func settingsArePersistedAndRestored() async throws {
        let suite = "AgentsSettingsTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: FileManager.default.temporaryDirectory.appending(path: "\(suite)/defaults").path))
        defaults.set([AgentsPlugin.manifest.id], forKey: "islet.disabledPlugins")
        let storage = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: storage) }
        func makePlugin() async throws -> AgentsPlugin {
            let registry = PluginRegistry(storageRoot: storage, userDefaults: defaults)
            return try #require(try await registry.register(AgentsPlugin.self).plugin as? AgentsPlugin)
        }

        let first = try await makePlugin()
        first.controller.display.historyLength = 3
        first.controller.display.usagePriority = .mostUsed
        first.controller.display.pillContent = .summary
        first.controller.display.showsResetTimes = false
        first.controller.alerts.finishedSound = false
        first.controller.answersCodexPermissionsInTerminal = true
        let server = try #require(T3Server(line: "http://127.0.0.1:1/mcp node1 key"))
        first.controller.connect(to: server)
        try await waitUntil { defaults.integer(forKey: "plugin.\(AgentsPlugin.manifest.id).historyLength") == 3 && defaults.object(forKey: "plugin.\(AgentsPlugin.manifest.id).finishedSound") as? Bool == false && defaults.bool(forKey: "plugin.\(AgentsPlugin.manifest.id).codexPermissionsInTerminal") && defaults.object(forKey: "plugin.\(AgentsPlugin.manifest.id).t3Servers") != nil }

        let restored = try await makePlugin()
        #expect(restored.controller.display.historyLength == 3)
        #expect(restored.controller.display.usagePriority == .mostUsed)
        #expect(restored.controller.display.pillContent == .summary)
        #expect(!restored.controller.display.showsResetTimes)
        #expect(!restored.controller.alerts.finishedSound)
        #expect(restored.controller.alerts.attentionSound)
        #expect(restored.controller.answersCodexPermissionsInTerminal)
        #expect(restored.controller.t3Connections.map(\.server) == [server])
    }

    @Test func aWindowMissingFromAReportCountsAsUnused() {
        let monitor = UsageMonitor(isEnabled: true)
        let weekly = UsageWindow(utilization: 41, resetsAt: nil)
        monitor.receive(UsageLimits(fiveHour: nil, sevenDay: weekly), from: .claudeCode)
        #expect(monitor.usage(of: .claudeCode) == UsageLimits(fiveHour: .unused, sevenDay: weekly))
    }

    @Test func hidingBothLimitsRemovesTheUsageBar() async throws {
        let controller = makeController()
        #expect(controller.visibleUsage.map { $0.limits.map(\.name) } == [["5-hour limit", "Weekly limit"]])
        let withBar = AgentsPlugin.contentSize(for: [], expanded: [], showsUsage: !controller.visibleUsage.isEmpty, historyLength: 8).height

        controller.display.showsFiveHourLimit = false
        #expect(controller.visibleUsage.map { $0.limits.map(\.name) } == [["Weekly limit"]])

        controller.display.showsWeeklyLimit = false
        #expect(controller.visibleUsage.isEmpty)
        let withoutBar = AgentsPlugin.contentSize(for: [], expanded: [], showsUsage: !controller.visibleUsage.isEmpty, historyLength: 8).height
        #expect(withBar - withoutBar == AgentsPlugin.usageBarHeight + AgentsPlugin.rowSpacing)
    }

    @Test func theUsageBarShowsEveryAgentWithTheLimitThatHasPriority() {
        let controller = makeController()
        controller.usage.receive(AntigravityQuota(buckets: [
            AntigravityQuota.Bucket(name: "3p-weekly", window: UsageWindow(utilization: 4, resetsAt: nil)),
            AntigravityQuota.Bucket(name: "gemini-weekly", window: UsageWindow(utilization: 18, resetsAt: nil)),
        ]))
        controller.usage.receive(UsageLimits(fiveHour: UsageWindow(utilization: 30, resetsAt: nil), sevenDay: UsageWindow(utilization: 84, resetsAt: nil)), from: .codex)

        #expect(controller.visibleUsage.map(\.agent) == [.claudeCode, .codex, .antigravity])
        #expect(controller.visibleUsage.map(\.headline.name) == ["5-hour limit", "5-hour limit", "Gemini"])
        controller.display.usagePriority = .mostUsed
        #expect(controller.visibleUsage.map(\.headline.name) == ["5-hour limit", "Weekly limit", "Gemini"])
        #expect(controller.visibleUsage.last?.limits.map(\.name) == ["Gemini", "3P"])
    }

    @Test func finishedAnnouncementsFollowTheFinishedPillSetting() {
        let controller = makeController()
        let finished = PillAnnouncement(text: "a finished", systemImage: "checkmark.circle.fill", tint: SessionColors.finishedTint)
        let attention = PillAnnouncement(text: "a · Has a question", systemImage: "exclamationmark.circle.fill", tint: SessionColors.attentionTint, priority: .attention)
        #expect(controller.shouldAnnounce(finished))

        controller.display.pillShowsFinished = false
        #expect(!controller.shouldAnnounce(finished))
        #expect(controller.shouldAnnounce(attention))

        controller.alerts.announcesInNotch = false
        #expect(!controller.shouldAnnounce(attention))
    }
}
