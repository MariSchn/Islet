import Foundation
import IsletCore
import IsletTestSupport
import Testing
@testable import AgentsPlugin

@MainActor
struct AgentsPluginSizingTests {
    @Test func contentGrowsWithSessionsUpToAScrollingMaximum() {
        func sessions(_ count: Int) -> [AgentSession] {
            (0..<count).map { AgentSession(id: "\($0)", agent: .claudeCode, host: nil, cwd: nil, task: nil, activity: nil, turn: .working, startedAt: .now, turnStartedAt: .now, updatedAt: .now) }
        }
        #expect(AgentsPlugin.contentSize(for: [], expanded: [], showsUsage: false, historyLength: 8) == CGSize(width: 520, height: 130))
        #expect(AgentsPlugin.contentSize(for: sessions(1), expanded: [], showsUsage: false, historyLength: 8) == CGSize(width: 520, height: 92))
        #expect(AgentsPlugin.contentSize(for: sessions(2), expanded: [], showsUsage: false, historyLength: 8) == CGSize(width: 520, height: 166))
        #expect(AgentsPlugin.contentSize(for: sessions(4), expanded: [], showsUsage: false, historyLength: 8) == AgentsPlugin.contentSize(for: sessions(9), expanded: [], showsUsage: false, historyLength: 8))
        let usage = AgentsPlugin.usageBarHeight + AgentsPlugin.rowSpacing
        #expect(AgentsPlugin.contentSize(for: [], expanded: [], showsUsage: true, historyLength: 8).height == 130 + usage)
        #expect(AgentsPlugin.contentSize(for: sessions(1), expanded: [], showsUsage: true, historyLength: 8).height == 92 + usage)
        #expect(AgentsPlugin.contentSize(for: sessions(9), expanded: [], showsUsage: true, historyLength: 8).height == AgentsPlugin.maxContentHeight + usage)
    }

    @Test func expandedRowsShowAtMostTheConfiguredNumberOfActions() {
        var session = AgentSession(id: "a", agent: .claudeCode, host: nil, cwd: nil, task: nil, activity: nil, turn: .working, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        session.activities = (0..<10).map { index in ActivityEntry(event: HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Grep", toolInput: .object(["pattern": .string("\(index)")])), at: .now, isComplete: true) }
        let three = AgentsPlugin.contentSize(for: [session], expanded: ["a"], showsUsage: false, historyLength: 3).height
        let five = AgentsPlugin.contentSize(for: [session], expanded: ["a"], showsUsage: false, historyLength: 5).height
        #expect(five == three + 2 * AgentsPlugin.activityEntryHeight)
        #expect(AgentsPlugin.visibleActivities(of: session, historyLength: 3).map(\.title) == ["Search 7", "Search 8", "Search 9"])
        #expect(AgentsPlugin.visibleActivities(of: session, historyLength: 20).count == 10)
        #expect(AgentsPlugin.contentSize(for: [session], expanded: [], showsUsage: false, historyLength: 3) == AgentsPlugin.contentSize(for: [session], expanded: [], showsUsage: false, historyLength: 5))
    }

    @Test func theScreenFillsTheSize() {
        let usage = UsageMonitor(isEnabled: true)
        let controller = AgentsController(token: "t", home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), port: 0, alerts: .silent, usage: usage)
        func unused() -> CGFloat {
            let size = AgentsPlugin.contentSize(for: controller.store.orderedSessions, expanded: controller.expandedSessionIDs, showsUsage: !controller.visibleUsage.isEmpty, historyLength: 8)
            return unusedHeight(of: size, showing: AgentsScreen(controller: controller))
        }
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/tmp/a", prompt: "Refactor the parser"))
        #expect(abs(unused()) <= 1)
        controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "b", cwd: "/tmp/b"))
        controller.toggleExpanded("b")
        usage.receive(UsageLimits(fiveHour: UsageWindow(utilization: 40, resetsAt: nil), sevenDay: UsageWindow(utilization: 10, resetsAt: nil)), from: .claudeCode)
        #expect(abs(unused()) <= 1)
    }

    @Test func requestsAndDetailsFillTheirPartOfTheRow() {
        let width = AgentsPlugin.contentWidth - 2 * AgentsPlugin.contentPadding - 2 * AgentsPlugin.rowPadding
        func unused(_ request: PendingRequest) -> CGFloat {
            unusedHeight(of: CGSize(width: width, height: AgentsPlugin.requestHeight(for: request)), showing: RequestView(request: request, begunAnswers: .constant(nil), showTerminal: {}) { _ in }, padding: 0)
        }
        #expect(abs(unused(PendingRequest(ToolCall(name: "Bash", input: .object(["command": .string("make build\nmake test\nmake install")])))!)) <= 1)
        for options in 1...3 {
            #expect(abs(unused(questionRequest(options: options))) <= 1)
            #expect(abs(unused(questionRequest(options: options, multiSelect: true))) <= 1)
        }

        var session = AgentSession(id: "a", agent: .claudeCode, host: nil, cwd: nil, task: nil, activity: nil, turn: .working, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        func unusedByDetails() -> CGFloat {
            unusedHeight(of: CGSize(width: width, height: AgentsPlugin.detailHeight(for: session, historyLength: 8)), showing: ActivityView(session: session, historyLength: 8), padding: 0)
        }
        #expect(abs(unusedByDetails()) <= 1)
        session.activities = (0..<3).map { _ in ActivityEntry(event: HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read"), at: .now, isComplete: true) }
        session.plan = "# Plan"
        session.details.costUSD = 1.23
        #expect(abs(unusedByDetails()) <= 1)
    }

    @Test func historyLengthStaysWithinItsRange() {
        var display = DisplaySettings()
        #expect(display.historyLength == 8)
        display.historyLength = 0
        #expect(display.historyLength == DisplaySettings.historyLengthRange.lowerBound)
        display.historyLength = 500
        #expect(display.historyLength == ActivityEntry.limit)
    }

    @Test func pendingRequestsMakeRowsTaller() {
        var session = AgentSession(id: "a", agent: .claudeCode, host: nil, cwd: nil, task: nil, activity: nil, turn: .working, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        let plain = AgentsPlugin.contentSize(for: [session], expanded: [], showsUsage: false, historyLength: 8).height
        session.pendingRequests = [PendingRequest(ToolCall(name: "Bash", input: .object(["command": .string("ls")])))!]
        let permission = AgentsPlugin.contentSize(for: [session], expanded: [], showsUsage: false, historyLength: 8).height
        #expect(permission > plain)
        session.pendingRequests = [PendingRequest(ToolCall(name: "AskUserQuestion", input: .object([
            "questions": .array([
                .object(["question": .string("Which?"), "options": .array([.object(["label": .string("A")]), .object(["label": .string("B")]), .object(["label": .string("C")])])]),
                .object(["question": .string("Multi?"), "multiSelect": .bool(true), "options": .array([.object(["label": .string("X")])])]),
            ]),
        ])))!]
        let question = AgentsPlugin.contentSize(for: [session], expanded: [], showsUsage: false, historyLength: 8).height
        #expect(question > permission)
        #expect(question <= AgentsPlugin.maxContentHeight)
    }

    @Test func expandedRowsGrowWithActivityAndPlan() {
        var session = AgentSession(id: "a", agent: .claudeCode, host: nil, cwd: nil, task: nil, activity: nil, turn: .working, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        let collapsed = AgentsPlugin.contentSize(for: [session], expanded: [], showsUsage: false, historyLength: 8).height
        let empty = AgentsPlugin.contentSize(for: [session], expanded: ["a"], showsUsage: false, historyLength: 8).height
        #expect(empty > collapsed)
        session.activities = (0..<3).map { _ in ActivityEntry(event: HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read"), at: .now, isComplete: true) }
        let withActivity = AgentsPlugin.contentSize(for: [session], expanded: ["a"], showsUsage: false, historyLength: 8).height
        #expect(withActivity == empty + 2 * AgentsPlugin.activityEntryHeight)
        session.plan = "# Plan"
        #expect(AgentsPlugin.contentSize(for: [session], expanded: ["a"], showsUsage: false, historyLength: 8).height > withActivity)
    }

    @Test func expandedRowsGrowWhenTheSessionHasACost() {
        var session = AgentSession(id: "a", agent: .claudeCode, host: nil, cwd: nil, task: nil, activity: nil, turn: .working, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        let without = AgentsPlugin.detailHeight(for: session, historyLength: 8)
        session.details.costUSD = 1.23
        session.details.linesAdded = 120
        session.details.linesRemoved = 45
        session.details.duration = .seconds(42 * 60)
        let withCost = AgentsPlugin.detailHeight(for: session, historyLength: 8)
        #expect(withCost == without + AgentsPlugin.activityHeaderHeight + AgentsPlugin.activityEntryHeight)
        #expect(session.details.sessionSummary == "$1.23 · +120 −45 · 42 min")
    }

    private func questionRequest(options: Int, multiSelect: Bool = false) -> PendingRequest {
        let labels = (0..<options).map { JSONValue.object(["label": .string("O\($0)")]) }
        return PendingRequest(ToolCall(name: "AskUserQuestion", input: .object([
            "questions": .array([.object(["question": .string("Q?"), "header": .string("H"), "multiSelect": .bool(multiSelect), "options": .array(labels)])]),
        ])))!
    }

    @Test func questionsWithoutHeaderOnlyReserveTheLinesTheyNeed() {
        let short = PendingRequest.Question(text: "Script language?", options: [])
        let long = PendingRequest.Question(text: String(repeating: "Should the script return the indices or the values? ", count: 3), options: [])
        let oneLine = AgentsPlugin.questionDetailHeight(for: [short])
        #expect(oneLine < AgentsPlugin.questionDetailHeight)
        #expect(AgentsPlugin.questionDetailHeight(for: [long]) == 2 * oneLine)
        #expect(AgentsPlugin.questionDetailHeight(for: [PendingRequest.Question(text: "Q?", header: "H", options: [])]) == AgentsPlugin.questionDetailHeight)
    }

    @Test func questionHeightIncludesTheOtherRow() {
        let fixed = 2 * AgentsPlugin.requestPadding + AgentsPlugin.questionDetailHeight + AgentsPlugin.requestSpacing
        let row = AgentsPlugin.requestButtonHeight + AgentsPlugin.requestSpacing
        #expect(AgentsPlugin.requestHeight(for: questionRequest(options: 1)) == fixed + 2 * row - AgentsPlugin.requestSpacing)
        #expect(AgentsPlugin.requestHeight(for: questionRequest(options: 3)) == fixed + 4 * row - AgentsPlugin.requestSpacing)
        #expect(AgentsPlugin.requestHeight(for: questionRequest(options: 3, multiSelect: true)) == fixed + 5 * row - AgentsPlugin.requestSpacing)
    }
}
